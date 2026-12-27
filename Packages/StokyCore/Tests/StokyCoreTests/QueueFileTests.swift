import Foundation
import Testing
import StokyAPI
@testable import StokyCore

/// What survives the process, against a real directory.
@MainActor
@Suite(.timeLimit(.minutes(2)))
struct QueueFileTests {
    let phone = Phone()
    var server: FakeServer { phone.server }

    private var setAside: [String] {
        get throws {
            try FileManager.default.contentsOfDirectory(atPath: phone.directory().path).filter { $0.contains("damaged") }
        }
    }

    // MARK: Missing, unreadable, corrupt

    @Test func aMissingFileIsAnEmptyQueue() {
        let queue = phone.open()
        #expect(queue.state.loaded)
        #expect(queue.sync == .synced)
    }

    @Test func anUnreadableFileIsNeverAnEmptyQueue() async throws {
        try phone.open().tick("before")
        let locked = phone.file.appendingPathExtension("locked")
        // A directory in its place: it exists and reading it fails, as root too.
        try FileManager.default.moveItem(at: phone.file, to: locked)
        try FileManager.default.createDirectory(at: phone.file, withIntermediateDirectories: false)

        let queue = phone.open()
        #expect(!queue.state.loaded)
        #expect(queue.sync == .unrepresented)
        queue.file.write = { _, _ in Issue.record("written over what could not be read") }
        try queue.tick("meanwhile")
        #expect(await queue.drain() == DrainReport())
        #expect(server.received.isEmpty)
        queue.file.write = AccountDirectory.write

        try FileManager.default.removeItem(at: phone.file)
        try FileManager.default.moveItem(at: locked, to: phone.file)
        server.answer = { _ in throw URLError(.timedOut) }
        await queue.drain()
        #expect(queue.pendingNames == ["before", "meanwhile"])
        #expect(queue.sync == .pending)
        #expect(phone.open().pendingNames == ["before", "meanwhile"])
    }

    @Test(arguments: ["", "{", "[]", #"{"v":2,"pending":[],"failed":[]}"#])
    func aCorruptFileIsSetAsideAndSaid(contents: String) async throws {
        try phone.open().tick("a")
        try Data(contents.utf8).write(to: phone.file)

        let queue = phone.open()
        #expect(queue.state.loaded)
        #expect(queue.state.damaged)
        #expect(queue.sync == .unrepresented)
        let name = try #require(try setAside.first)
        #expect(name == "queue-damaged-2027-01-15T080000.000Z.json")
        #expect(try Data(contentsOf: phone.directory().appending(path: name)) == Data(contents.utf8))

        try queue.tick("b")
        #expect(await queue.drain().sent == 1)
        #expect(phone.open().sync == .synced)
        #expect(try setAside.count == 1)
    }

    @Test func oneBadChangeDoesNotLoseTheRest() async throws {
        let first = phone.open()
        for name in ["a", "b", "c"] { try first.tick(name) }
        let text = try String(contentsOf: phone.file, encoding: .utf8)
        let bad = first.state.pending[1].id.uuidString
        try Data(text.replacingOccurrences(of: bad, with: "nonsense").utf8).write(to: phone.file)

        let queue = phone.open()
        #expect(queue.pendingNames == ["a", "c"])
        #expect(queue.sync == .unrepresented)
        #expect(try setAside.count == 1)
        #expect(phone.open().pendingNames == ["a", "c"])
        #expect(await queue.drain().sent == 2)
    }

    // MARK: Saves that fail

    @Test func aFailedSaveKeepsTheChangeSendsItAndSaysSo() async throws {
        let queue = phone.open()
        queue.file.write = { _, _ in throw CocoaError(.fileWriteOutOfSpace) }
        try queue.tick("a")
        try queue.tick("b")
        #expect(queue.sync == .unsaved)
        #expect(queue.state.pending.count == 2)

        server.answer = { $0.name == "a" ? .ok : .refusal(503) }
        #expect(await queue.drain().sent == 1)
        #expect(queue.sync == .unsaved)

        queue.file.write = AccountDirectory.write
        await queue.drain()
        #expect(queue.sync == .pending)
        #expect(phone.open().pendingNames == ["b"])
    }

    // MARK: What is on disk when

    @Test func theFirstAttemptIsOnDiskBeforeTheSendAndOnlyThat() async throws {
        let queue = phone.open()
        try queue.tick("a")
        var saves = 0
        queue.file.write = { data, url in
            saves += 1
            try AccountDirectory.write(data, to: url)
        }
        var stamps: [Date?] = []
        server.answer = { [phone] _ in
            stamps.append(phone.open().state.pending[0].firstAttemptAt)
            throw URLError(.timedOut)
        }
        await queue.drain()
        #expect(stamps == [phone.clock])
        #expect(saves == 1)

        await queue.drain()
        #expect(saves == 1, "a resend rewrites nothing")
    }

    /// The crash table: the process dies just before or just after each write.
    /// Whatever the disk held then, no change a person was told about is lost.
    @Test func noCrashLosesAChange() async throws {
        struct Moment {
            var root: URL
            /// Enqueued, as far as the person knows.
            var owed: Set<String>
            var answered: Set<String>
        }
        var moments: [Moment] = []
        var owed: Set<String> = []
        var answered: Set<String> = []
        let copies = phone.root.appendingPathExtension("copies")
        defer { try? FileManager.default.removeItem(at: copies) }
        try FileManager.default.createDirectory(at: copies, withIntermediateDirectories: true)

        func photograph() throws {
            let copy = copies.appending(path: "\(moments.count)")
            if FileManager.default.fileExists(atPath: phone.root.path) {
                try FileManager.default.copyItem(at: phone.root, to: copy)
            }
            moments.append(Moment(root: copy, owed: owed, answered: answered))
        }

        let queue = phone.open()
        queue.file.write = { data, url in
            try photograph()
            try AccountDirectory.write(data, to: url)
            try photograph()
        }
        var lost = true
        server.answer = { received in
            try photograph()
            if received.name == "b", lost {
                lost = false
                throw URLError(.networkConnectionLost)
            }
            answered.insert(received.name)
            return received.name == "c" ? .refusal(403) : .ok
        }
        for name in ["a", "b", "c", "d"] {
            try queue.tick(name)
            owed.insert(name)
            phone.clock += 1
        }
        await queue.drain()
        await queue.drain()
        #expect(answered == owed)
        // Two around each of the 4 enqueues, 4 stamps and 4 removals; 5 sends.
        #expect(moments.count == 29)

        for moment in moments {
            let relaunched = Phone(root: moment.root)
            relaunched.clock = phone.clock
            let reopened = relaunched.open()
            #expect(!reopened.state.damaged)
            let refused = Set(reopened.failedNames)
            await reopened.drain()
            let sent = relaunched.server.names
            #expect(sent == sent.sorted(), "in the order they were made")
            #expect(moment.owed.isSubset(of: moment.answered.union(sent).union(refused)))
            #expect(reopened.state.pending.isEmpty)
        }
    }

    /// What a kill at any instant would leave, looked at from outside: the test
    /// below only samples it.
    @Test func nobodyEverSeesHalfAFile() async throws {
        let file = phone.file
        let data = Data(repeating: 65, count: 1_000_000)
        try AccountDirectory.write(data, to: file)
        let writer = Task.detached {
            for _ in 0..<200 { try AccountDirectory.write(data, to: file) }
        }
        let reader = Task.detached {
            var torn = 0
            for _ in 0..<2_000 where try Data(contentsOf: file).count != data.count { torn += 1 }
            return torn
        }
        #expect(try await reader.value == 0)
        try await writer.value
    }

    @Test func aKilledWriterNeverLeavesATornFile() async throws {
        let queue = phone.open()
        // Two megabytes, so that most of the loop is spent inside a write.
        for _ in 0..<20 { try queue.tick(String(repeating: "x", count: 50_000)) }
        for round in 0..<30 {
            let path = phone.file.path
            let delay = UInt32(20_000 + round * 1_300)
            await #expect(processExitsWith: .signal(SIGKILL)) { [path = path as String, delay = delay as UInt32] in
                let file = URL(filePath: path)
                let data = try Data(contentsOf: file)
                Thread.detachNewThread {
                    usleep(delay)
                    kill(getpid(), SIGKILL)
                }
                while true { try AccountDirectory.write(data, to: file) }
            }
            // Not `==` inside: a failure would print four megabytes.
            let intact = phone.open().state == queue.state
            #expect(intact)
        }
    }
}
