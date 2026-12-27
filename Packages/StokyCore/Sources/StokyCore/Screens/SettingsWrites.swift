import Foundation
import StokyAPI

/// How Configuración's screens write: straight to the server, with one answer
/// each. Nil is saved; a phrase is why not, for the notice, the row or the
/// sheet it was asked from.
extension AccountSession {
    /// - Parameter refused: the web's words for the server's no.
    func settle(refused: (TRPCError) -> Phrase, _ call: @MainActor () async throws -> Void) async -> Phrase? {
        do {
            try await call()
        } catch {
            if let failure = failure(of: error, refused: refused) { return failure }
        }
        reads.serverChanged()
        return nil
    }

    /// Nil when it was applied all the same and only its answer was lost.
    private func failure(of error: any Error, refused: (TRPCError) -> Phrase) -> Phrase? {
        switch outcome(of: error) {
        case .applied:
            return nil
        case .refused(let no):
            // What the person chose from is out of date.
            if ["NOT_FOUND", "CONFLICT"].contains(no.code) { reads.serverChanged() }
            // The web is on its way to /login by now.
            return no.httpStatus == 401 ? .web("security.passkeysSignedOut") : refused(no)
        case .notSent:
            return .writeNotSent
        case .unknown:
            reads.serverChanged()
            return .writeUnknown
        }
    }

    // MARK: Configuración

    /// `HouseholdSettings.tsx`. An empty `tabName` or `appName` is the default.
    public func rename(household names: HouseholdNames) async -> Phrase? {
        let failure = await settle(refused: { _ in .web("household.renameFailed") }) {
            _ = try await client.call(Procedures.Household.update, names.input)
        }
        if failure == nil { try? await refresh() }
        return failure
    }

    /// `SnackbarDurationControl.tsx`. It says when it fails and the web does
    /// not: there the choice holds on the device anyway, here it does not.
    public func setNotices(_ duration: SnackbarDuration) async -> Phrase? {
        let failure = await settle(refused: { _ in .web("stores.saveFailed") }) {
            _ = try await client.call(Procedures.Auth.setSnackbarDuration, SnackbarPreference(snackbarDuration: duration))
        }
        if failure == nil { try? await refresh() }
        return failure
    }

    // MARK: Seguridad

    /// `ChangePasswordForm.tsx`. The server ends a bearer session with the
    /// others, so this one is over too. What was not sent stays: it is the same
    /// person who signs in again.
    public func changePassword(_ form: PasswordChange) async -> Phrase? {
        let failure = await settle(refused: PasswordChange.refusal) {
            _ = try await client.call(Procedures.Auth.changePassword, ChangePasswordInput(
                currentPassword: form.current, newPassword: form.new))
        }
        if failure == nil { ended() }
        return failure
    }
}

extension Accounts {
    /// Ends sessions that this device's is one of, and then leaves it:
    /// `use-end-session.ts`. A refusal discards nothing.
    /// - Parameter sendingFirst: goes on only when every change was sent.
    public func leave(_ session: AccountSession, by ending: SessionEnding, password: String, sendingFirst: Bool) async -> Phrase? {
        if sendingFirst {
            let refused = session.queue.state.failed.count
            await session.outbox.send()
            let left = session.queue.state
            guard left.pending.isEmpty, left.failed.count <= refused else { return .web("security.endFailedUnsent") }
        }
        if let failure = await session.settle(refused: ending.refusal, { _ = try await ending.call(session.client, password) }) {
            return failure
        }
        session.ended()
        do {
            try await signOut(session, tellingServer: false)
            return nil
        } catch {
            return .app("signOut.notRemoved")
        }
    }
}
