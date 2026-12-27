import Foundation
import StokyAPI
import Testing
@testable import StokyCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct ReceiptsPhotoTests {
    @Test func theLongEdgeIsBroughtToWhatTheServerKeeps() {
        #expect(ReceiptsPhoto.size(width: 8000, height: 6000) == CGSize(width: 4000, height: 3000))
        #expect(ReceiptsPhoto.size(width: 6000, height: 8000) == CGSize(width: 3000, height: 4000))
    }

    @Test func aSmallerOneIsLeftAsItIs() {
        #expect(ReceiptsPhoto.size(width: 3000, height: 4000) == CGSize(width: 3000, height: 4000))
        #expect(ReceiptsPhoto.size(width: 800, height: 1999) == CGSize(width: 800, height: 1999))
    }

    private static let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0])

    @Test func onlyWhatTheServerWouldChangeIsDrawnAgain() {
        #expect(ReceiptsPhoto.typeToSendAsItIs(Self.jpeg, width: 3000, height: 4000) == .jpeg)
        #expect(ReceiptsPhoto.typeToSendAsItIs(Self.jpeg, width: 3000, height: 4001) == nil)
        #expect(ReceiptsPhoto.typeToSendAsItIs(Self.jpeg, width: 4032, height: 3024) == nil)
        let full = Self.jpeg + Data(count: ReceiptsPhoto.maxBytes - Self.jpeg.count)
        #expect(ReceiptsPhoto.typeToSendAsItIs(full, width: 3000, height: 4000) == .jpeg)
        #expect(ReceiptsPhoto.typeToSendAsItIs(full + Data([0]), width: 3000, height: 4000) == nil)
    }

    @Test func theTypeIsReadFromTheBytesAsTheServerDoes() {
        func type(_ text: String) -> UploadReceiptInput.MIMEType? { ReceiptsPhoto.type(of: Data(text.utf8)) }
        #expect(type("....ftypheic....") == .heic)
        #expect(type("....ftypmif1....") == .heic)
        // A film, and a sound: the same containers.
        #expect(type("....ftypisom....") == nil)
        #expect(type("RIFF....WAVE") == nil)
        #expect(type("RIFF....WEBP") == .webp)
        #expect(ReceiptsPhoto.type(of: Data([0x89, 0x50, 0x4E, 0x47, 0x0D])) == .png)
        #expect(type("GIF89a") == nil)
        #expect(type("") == nil)
    }

    /// A till roll: no edge may come to nothing.
    @Test func aVeryLongOneKeepsAWidth() {
        #expect(ReceiptsPhoto.size(width: 3, height: 40_000) == CGSize(width: 1, height: 4000))
    }

    @Test func megabytesToOneDecimal() {
        #expect(ReceiptsPhoto.megabytes(ReceiptsPhoto.maxBytes) == 10)
        #expect(ReceiptsPhoto.megabytes(11_010_048) == 10.5)
    }

    @Test func theServersPictureIsBytes() throws {
        let data = try #require(ReceiptsPhoto.data(from: captured(Procedures.Receipt.getImage)))
        #expect(data.prefix(2) == Data([0xFF, 0xD8]))
        #expect(ReceiptsPhoto.data(from: "nothing") == nil)
    }
}

@MainActor
struct ReceiptsUploadTests {
    let phone = SignInPhone()
    let upload = ReceiptsUpload()
    let photo = ReceiptsPicture(Data([1, 2, 3]), .heic)
    static let received = ScriptedServer.Answer(body: """
    {"result":{"data":{"json":{"id":"r1","status":"UPLOADING","storeId":null,"createdAt":"2026-04-01T10:00:00.000Z"}}}}
    """)

    private func sent() throws -> JSONValue? {
        try phone.server.calls(to: "receipt.upload").last?.httpBody.map { try JSONValue.parse($0) }?["json"]
    }

    @Test func aPhotoOverTheLimitIsRefusedBeforeItIsSent() async throws {
        let session = try await phone.session()
        upload.accept(photo)
        upload.accept(ReceiptsPicture(Data(count: ReceiptsPhoto.maxBytes + 1), .jpeg))
        #expect(upload.tooLarge == ReceiptsPhoto.maxBytes + 1)
        #expect(upload.photo == nil)
        await upload.send(storeId: nil, storeName: nil, in: session)
        #expect(phone.server.calls(to: "receipt.upload").isEmpty)
        upload.accept(ReceiptsPicture(Data(count: ReceiptsPhoto.maxBytes), .jpeg))
        #expect(upload.tooLarge == nil)
        #expect(upload.photo != nil)
    }

    @Test func itGoesAsBase64WithItsTypeAndItsShop() async throws {
        let session = try await phone.session()
        phone.server.answers["receipt.upload"] = Self.received
        upload.accept(photo)
        await upload.send(storeId: nil, storeName: "Frutería Paqui", in: session)
        #expect(upload.sent == .receipt("r1"))
        let input = try sent()
        #expect(input?["fileBase64"]?.stringValue == "AQID")
        #expect(input?["mimeType"]?.stringValue == "image/heic")
        #expect(input?["storeName"]?.stringValue == "Frutería Paqui")
        #expect(input?["storeId"] == nil)
    }

    @Test func itIsSentOnce() async throws {
        let session = try await phone.session()
        phone.server.answers["receipt.upload"] = Self.received
        upload.accept(photo)
        async let first: Void = upload.send(storeId: nil, storeName: nil, in: session)
        async let second: Void = upload.send(storeId: nil, storeName: nil, in: session)
        _ = await (first, second)
        await upload.send(storeId: nil, storeName: nil, in: session)
        #expect(phone.server.calls(to: "receipt.upload").count == 1)
    }

    @Test func aFailureKeepsThePhotoAndSaysWhy() async throws {
        let session = try await phone.session()
        upload.accept(photo)
        let cases: [(ScriptedServer.Answer, Phrase)] = [
            (.refusal(400), .web("receipts.uploadError")),
            (.offline, .writeNotSent),
            (.init(failure: .networkConnectionLost), .writeUnknown),
            (.init(status: 502, body: "Bad gateway"), .writeUnknown),
        ]
        for (answer, phrase) in cases {
            phone.server.answers["receipt.upload"] = answer
            await upload.send(storeId: nil, storeName: nil, in: session)
            #expect(session.notices.visible.map(\.phrase) == [phrase])
            #expect(upload.photo == photo)
            #expect(upload.sent == nil)
            #expect(!upload.isSending)
            session.notices.dismiss(try #require(session.notices.visible.first?.id))
        }
        #expect(phone.server.calls(to: "receipt.upload").count == cases.count)
    }

    @Test func tooManySaysHowLong() async throws {
        let session = try await phone.session()
        var answer = ScriptedServer.Answer.refusal(429)
        answer.headers = ["Retry-After": "61"]
        phone.server.answers["receipt.upload"] = answer
        upload.accept(photo)
        await upload.send(storeId: nil, storeName: nil, in: session)
        #expect(session.notices.visible.first?.phrase == .app("receipts.uploadWait", ["minutes": 2]))
    }

    /// It is there: sending it again would make two.
    @Test func anAnswerThatCannotBeReadIsAReceiptAllTheSame() async throws {
        let session = try await phone.session()
        upload.accept(photo)
        await upload.send(storeId: nil, storeName: nil, in: session)
        #expect(upload.sent == .unnamed)
        #expect(session.notices.visible.isEmpty)
    }
}

/// Answers the status, one after another; the last one for ever.
@MainActor
struct ReceiptsReadingTests {
    let phone = SignInPhone()

    private static func status(_ status: String) -> ScriptedServer.Answer {
        .init(body: #"{"result":{"data":{"json":{"id":"r1","status":"\#(status)","progress":{"total":0,"processed":0}}}}}"#)
    }

    private final class Waits { var seconds: [TimeInterval] = [] }

    /// - Returns: how it ended, the waits, and where it goes.
    private func follow(_ answers: [ScriptedServer.Answer], role: String = "MEMBER") async throws
        -> (reading: ReceiptsReading, waits: [TimeInterval], destination: ReceiptStatus.Destination?) {
        let session = try await phone.session(role: role)
        let waits = Waits()
        let server = phone.server
        server.answers["receipt.getStatus"] = answers[0]
        let reading = ReceiptsReading(receiptId: "r1") { seconds in
            waits.seconds.append(seconds)
            guard waits.seconds.count < answers.count else { throw CancellationError() }
            server.answers["receipt.getStatus"] = answers[waits.seconds.count]
        }
        let destination = await reading.follow(in: session)
        return (reading, waits.seconds, destination)
    }

    @Test func itAsksEachSecondUntilItIsReadAndThenStops() async throws {
        let end = try await follow([.init(status: 200, body: Self.status("UPLOADING").body), Self.status("PROCESSING"),
                                    Self.status("PARSED"), Self.status("NEEDS_REVIEW"), Self.status("NEEDS_REVIEW")])
        #expect(end.waits == [1, 1, 1])
        #expect(end.destination == .review)
        #expect(phone.server.calls(to: "receipt.getStatus").count == 4)
    }

    @Test func whereEachEndGoes() async throws {
        #expect(try await follow([Self.status("CONFIRMED")]).destination == .review)
        #expect(try await follow([Self.status("APPLIED")]).destination == .applied)
        let failed = try await follow([Self.status("FAILED")])
        #expect(failed.destination == nil)
        #expect(failed.reading.report?.status == .failed)
        #expect(failed.waits.isEmpty)
        #expect(failed.reading.problem == nil)
    }

    /// Tickets, asked seconds ago and so still fresh, says that it is being read.
    @Test(arguments: ["NEEDS_REVIEW", "FAILED"]) func whatWasSeenWhileItWasReadIsAskedForAgain(_ end: String) async throws {
        let session = try await phone.session()
        phone.server.answers["receipt.list"] = .init(body: String(decoding: try contract("receipt.list"), as: UTF8.self))
        let list = Loader(Procedures.Receipt.list, ReceiptListInput(limit: 50))
        await list.load(from: session.reads)
        phone.server.answers["receipt.getStatus"] = Self.status("PROCESSING")
        let reading = ReceiptsReading(receiptId: "r1") { [phone] _ in
            await list.load(from: session.reads)
            #expect(phone.server.calls(to: "receipt.list").count == 1, "nothing has changed yet")
            phone.server.answers["receipt.getStatus"] = Self.status(end)
        }
        _ = await reading.follow(in: session)
        await list.load(from: session.reads)
        #expect(phone.server.calls(to: "receipt.list").count == 2)
    }

    @Test func itWaitsLongerWhenNobodyAnswersAndSaysSoAtTheThird() async throws {
        let twice = try await follow([Self.status("PROCESSING"), .offline, .offline])
        #expect(twice.waits == [1, 2, 4])
        #expect(twice.reading.problem == nil)
        let thrice = try await follow([.offline, .offline, .offline])
        #expect(thrice.reading.problem == .nothingSaved)
        let broken = try await follow([.refusal(500), .refusal(500), .refusal(500)])
        #expect(broken.reading.problem == .failed)
    }

    @Test func anAnswerForgetsTheMisses() async throws {
        let end = try await follow([.offline, .offline, .offline, Self.status("PROCESSING"), .offline])
        #expect(end.waits == [2, 4, 8, 1, 2])
        #expect(end.reading.problem == nil)
    }

    @Test func aReceiptThatIsGoneSaysSo() async throws {
        let gone = try await follow([.init(status: 404, body: FakeServer.Answer.notFound.body)])
        #expect(gone.reading.isNotFound)
        #expect(gone.waits.isEmpty)
    }

    @Test func aSessionThatEndedStopsIt() async throws {
        let session = try await phone.session()
        phone.server.answers["receipt.getStatus"] = .ended
        let reading = ReceiptsReading(receiptId: "r1") { _ in Issue.record("asked again") }
        #expect(await reading.follow(in: session) == nil)
        #expect(session.needsSignIn)
        #expect(reading.problem == .failed)
    }

    @Test func aThrottleIsRespectedAndNoWaitIsEndless() {
        let throttled = TRPCClientError.server(TRPCError(code: "TOO_MANY_REQUESTS", httpStatus: 429, message: "", retryAfter: 40))
        #expect(ReceiptsReading.step(after: throttled, misses: 1) == .ask(after: 40))
        #expect(ReceiptsReading.step(after: offline, misses: 12) == .ask(after: 30))
    }

    /// The screen went away while it was being asked: not a miss.
    @Test func leavingIsNotAFailure() async throws {
        let session = try await phone.session()
        phone.server.answers["receipt.getStatus"] = .init(failure: .cancelled)
        let reading = ReceiptsReading(receiptId: "r1") { _ in Issue.record("asked again") }
        let task = Task { await reading.follow(in: session) }
        task.cancel()
        #expect(await task.value == nil)
        #expect(reading.problem == nil)
    }
}
