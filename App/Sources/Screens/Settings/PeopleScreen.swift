import StokyAPI
import StokyCore
import SwiftUI

/// Personas (`src/app/(dashboard)/settings/people/page.tsx`): who is in the
/// household and what each may do. Whoever does not administer it is refused the
/// list, and gets the web's load error.
struct PeopleScreen: View {
    private enum Sheet: Identifiable {
        case password(Member), sessions(Member), twoFactor(Member)

        var id: String {
            switch self {
            case .password(let member): "password \(member.id)"
            case .sessions(let member): "sessions \(member.id)"
            case .twoFactor(let member): "twoFactor \(member.id)"
            }
        }
    }

    @Environment(AccountSession.self) private var session
    @Environment(ReadCache.self) private var reads
    @State private var members = Loader(Procedures.Household.members)
    @State private var sheet: Sheet?
    @State private var ending: SessionEnding?

    var body: some View {
        let title = Messages.text("household.peopleTitle")
        PageScaffold(title: title, width: .form, onRefresh: { await members.refresh() }) {
            SyncBanner()
            if let people = members.value {
                PageHeader(title: title, intro: Messages.text("household.peopleIntro"))
                Staleness(loader: members)
                // Not lazy: a row holds a choice that is not saved yet.
                VStack(spacing: Spacing.m) {
                    ForEach(people) { member in
                        MemberRow(member: member) { sheet = .password(member) } onSessions: {
                            sheet = .sessions(member)
                        } onTwoFactor: {
                            sheet = .twoFactor(member)
                        }
                    }
                }
                NewMemberForm()
                if MemberActions.mayEndHousehold(session.me) {
                    PageSection(title: Messages.text("household.endAllHouseholdTitle")) {
                        Text(Messages.text("household.endAllHouseholdIntro")).settingsNote()
                        Button(Messages.text("household.endAllHouseholdButton")) { ending = .household }
                            .buttonStyle(.stoky(.destructive))
                    }
                    .padding(.top, Spacing.l)
                }
            } else {
                PageHeader(title: title)
                PageState(phase: members.phase) { Task { await members.refresh() } }
            }
        }
        .task(id: members.trigger(reads)) { await members.load(from: reads) }
        .sheet(item: $sheet) { shown in
            switch shown {
            case .password(let member):
                MemberPasswordSheet(member: member) { await setPassword(of: member, to: $0) }
            case .sessions(let member):
                MemberSessionsSheet(member: member) { await endSessions(of: member, one: $0) }
            case .twoFactor(let member):
                ReauthSheet(
                    title: Messages.text("household.removeTwoFactorTitle", ["name": member.name]),
                    explanation: Messages.text("household.removeTwoFactorBody"),
                    actions: [.removeTwoFactor]
                ) { password, _ in
                    finish(await session.removeTwoFactor(of: member, password: password),
                           .web("household.removeTwoFactorDone", ["name": .string(member.name)]))
                }
            }
        }
        .sheet(item: $ending) { SessionEndingSheet(ending: $0, open: $ending) }
    }

    private func setPassword(of member: Member, to password: String) async -> Phrase? {
        finish(await session.setPassword(of: member, to: password),
               .web("household.resetDone", ["name": .string(member.name)]))
    }

    private func endSessions(of member: Member, one: DeviceSession?) async -> Phrase? {
        let failure = await session.endSessions(of: member, one: one)
        guard let one else { return finish(failure, .web("household.revokeDone", ["name": .string(member.name)])) }
        if failure == nil {
            // The sheet stays, a row shorter.
            session.notices.done(.web("household.memberSessionsEndedOne",
                                      ["name": .string(member.name), "device": .string(one.title)]))
        } else if let failure, sheet == nil {
            session.notices.failed(failure)
        }
        return failure
    }

    /// Closes the sheet and says it is done, or gives the sheet its failure
    /// back; one that was closed meanwhile has it said for it.
    private func finish(_ failure: Phrase?, _ done: Phrase) -> Phrase? {
        if let failure {
            if sheet == nil { session.notices.failed(failure) }
        } else {
            sheet = nil
            session.notices.done(done)
        }
        return failure
    }
}

private extension HouseholdRole {
    var title: String { Messages.text("household.role\(rawValue)") }
}

// MARK: One person

private struct MemberRow: View {
    let member: Member
    let onPassword: () -> Void
    let onSessions: () -> Void
    let onTwoFactor: () -> Void

    @Environment(AccountSession.self) private var session
    @State private var chosen: HouseholdRole?
    @State private var isRemoving = false
    @State private var isWorking = false
    @State private var isSavingRole = false
    @State private var failure: Phrase?

    var body: some View {
        ItemRow(title: member.name, meta: [
            RowMeta(label: Messages.text("household.addEmail"), value: member.email),
            RowMeta(label: Messages.text("household.twoFactorLabel"),
                    value: Messages.text(member.twoFactorEnabled == true ? "household.twoFactorOn" : "household.twoFactorOff")),
        ]) {
            Badge(text: member.role.title)
        } actions: {
            VStack(alignment: .leading, spacing: Spacing.m) {
                if isRemoving { question } else { controls }
                if let failure { DangerBox(Messages.text(failure)) }
            }
            // Wider than any row, so that it takes the whole line.
            .frame(idealWidth: PageWidth.index.rawValue, maxWidth: .infinity, alignment: .leading)
            .disabled(isWorking)
        }
    }

    @ViewBuilder private var controls: some View {
        let actions = MemberActions(member, me: session.me)
        let role = chosen ?? member.role
        Field(label: Messages.text("household.roleFor", ["name": member.name])) {
            MenuPicker(choices: [HouseholdRole.owner, .admin, .member, .kitchen].map { Choice($0, $0.title) },
                       selection: Binding { role } set: { chosen = $0 })
        }
        // Touching the menu changes nothing: a role can lock a household out.
        Button(Messages.text(isSavingRole ? "household.roleSaving" : "household.roleSave")) { save(role) }
            .buttonStyle(.stoky())
            .disabled(role == member.role)
        if actions.manage {
            FlowLayout {
                Button(Messages.text("household.resetButton")) { open(onPassword) }
                    .buttonStyle(.stoky(.ghost))
                Button(Messages.text("household.memberSessionsButton")) { open(onSessions) }
                    .buttonStyle(.stoky(.outline))
                if actions.removeTwoFactor {
                    Button(Messages.text("household.removeTwoFactorButton")) { open(onTwoFactor) }
                        .buttonStyle(.stoky(.ghost))
                }
                Button(Messages.text("household.removeButton")) {
                    failure = nil
                    isRemoving = true
                }
                .buttonStyle(.stoky(.destructiveGhost))
            }
        }
    }

    private var question: some View {
        DangerBox(Messages.text("household.removeConfirmTitle", ["name": member.name])) {
            Text(Messages.text("household.removeConfirmBody"))
            FlowLayout {
                Button(Messages.text("household.removeConfirm")) { remove() }
                    .buttonStyle(.stoky(.destructive))
                Button(Messages.text("household.removeCancel")) {
                    failure = nil
                    isRemoving = false
                }
                .buttonStyle(.stoky(.outline))
            }
        }
    }

    private func open(_ sheet: () -> Void) {
        failure = nil
        sheet()
    }

    private func save(_ role: HouseholdRole) {
        isSavingRole = true
        act {
            await session.setRole(of: member, to: role)
        } done: {
            chosen = nil
            session.notices.done(.web("household.roleDone", ["name": .string(member.name), "role": .string(role.title)]))
        }
    }

    private func remove() {
        act {
            await session.remove(member)
        } done: {
            isRemoving = false
            session.notices.done(.web("household.removeDone", ["name": .string(member.name)]))
        }
    }

    /// The server does these without a password, so the phone asks whose it is.
    private func act(_ write: @escaping () async -> Phrase?, done: @escaping () -> Void) {
        failure = nil
        isWorking = true
        Task {
            if await DeviceOwner.isConfirmed(orSay: { failure = $0 }) {
                failure = await write()
                if failure == nil { done() }
            }
            isWorking = false
            isSavingRole = false
        }
    }
}

// MARK: Their password

/// `src/components/household/ResetMemberPasswordDialog.tsx`.
private struct MemberPasswordSheet: View {
    let member: Member
    let submit: (String) async -> Phrase?

    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var refusal: Phrase?
    @State private var refusals = 0
    @State private var isWorking = false

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.l) {
            Text(Messages.text("household.resetBody")).font(.stokyBody).foregroundStyle(Color.stokyMutedForeground)
            FormErrorSummary(title: Messages.text("household.resetRefusedTitle"),
                             messages: refusal.map { [Messages.text($0)] } ?? [], refusals: refusals)
            Field(label: Messages.text("household.resetPassword"),
                  hint: Messages.text("household.resetPasswordHint", ["min": PasswordRule.shortest])) {
                SecureField("", text: $password)
                    .textContentType(.newPassword)
                    .submitLabel(.go)
                    .onSubmit(save)
                    .stokyInput()
            }
            FlowLayout {
                Button(Messages.text(isWorking ? "household.resetWorking" : "household.resetSubmit"), action: save)
                    .buttonStyle(.stoky())
                Button(Messages.text("common.cancel")) { dismiss() }
                    .buttonStyle(.stoky(.outline))
            }
            .disabled(isWorking)
        }
        .stokySheet(title: Messages.text("household.resetTitle", ["name": member.name]))
    }

    private func save() {
        guard !isWorking else { return }
        refusal = nil
        isWorking = true
        Task {
            defer { isWorking = false }
            // Too short is said before the phone asks for a face.
            if PasswordRule.isLongEnough(password) {
                guard await DeviceOwner.isConfirmed(orSay: refuse) else { return }
            }
            if let failure = await submit(password) { refuse(failure) }
        }
    }

    private func refuse(_ why: Phrase) {
        refusal = why
        refusals += 1
    }
}

// MARK: Their sessions

/// `src/components/household/MemberSessionsDialog.tsx`. No password: nothing is
/// destroyed, and they sign in again with theirs.
private struct MemberSessionsSheet: View {
    let member: Member
    /// Every one of them, for nil.
    let end: (DeviceSession?) async -> Phrase?

    @Environment(AccountSession.self) private var session
    @Environment(ReadCache.self) private var reads
    @Environment(\.dismiss) private var dismiss
    @State private var sessions: Loader<UserIDInput, [DeviceSession]>
    @State private var failure: Phrase?
    @State private var isWorking = false
    @State private var endsAll = false

    init(member: Member, end: @escaping (DeviceSession?) async -> Phrase?) {
        self.member = member
        self.end = end
        _sessions = State(initialValue: Loader(Procedures.Household.memberSessions, UserIDInput(userId: member.id)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.l) {
            Text(Messages.text("household.memberSessionsBody")).font(.stokyBody).foregroundStyle(Color.stokyMutedForeground)
            if let failure { DangerBox(Messages.text(failure)) }
            Staleness(loader: sessions)
            list
            FlowLayout {
                Button(Messages.text("household.memberSessionsDone")) { dismiss() }
                    .buttonStyle(.stoky(.outline))
                Button(Messages.text(endsAll ? "household.memberSessionsWorking" : "household.memberSessionsEndAll")) { run(nil) }
                    .buttonStyle(.stoky())
                    .disabled(isWorking || sessions.value?.isEmpty != false)
            }
        }
        .stokySheet(title: Messages.text("household.memberSessionsTitle", ["name": member.name]))
        .task(id: sessions.trigger(reads)) { await sessions.load(from: reads) }
    }

    @ViewBuilder private var list: some View {
        if let open = sessions.value {
            if open.isEmpty {
                Text(Messages.text("household.memberSessionsNone", ["name": member.name]))
                    .font(.stokyBody)
                    .foregroundStyle(Color.stokyMutedForeground)
            }
            ForEach(open) { one in
                ItemRow(title: one.title, density: .compact, meta: one.meta(expiry: false), actions: {
                    Button(Messages.text("household.memberSessionsEndOne")) { run(one) }
                        .buttonStyle(.stoky(.ghost))
                        .accessibilityLabel(Text(Messages.text("household.memberSessionsEndOneNamed", ["device": one.title])))
                        .disabled(isWorking)
                })
            }
        } else if sessions.phase == .failed {
            DangerBox(Messages.text(MemberActions.unreadableSessions(member, me: session.me))) {
                Button(Messages.text("household.retry")) { Task { await sessions.refresh() } }
                    .buttonStyle(.stoky(.outline, size: .small))
            }
        } else {
            SectionState(phase: sessions.phase) { Task { await sessions.refresh() } }
        }
    }

    private func run(_ one: DeviceSession?) {
        failure = nil
        isWorking = true
        endsAll = one == nil
        Task {
            failure = await end(one)
            isWorking = false
            endsAll = false
        }
    }
}

// MARK: A new account

private struct NewMemberForm: View {
    @Environment(AccountSession.self) private var session
    @State private var new = NewMember()
    @State private var failure: Phrase?
    @State private var isWorking = false

    var body: some View {
        SettingsCard {
            Text(Messages.text("household.addTitle"))
                .font(.stokySectionTitle)
                .foregroundStyle(Color.stokyHeading)
                .accessibilityAddTraits(.isHeader)
                .accessibilityHeading(.h2)
            Field(label: Messages.text("household.addName")) {
                TextField("", text: $new.name)
                    .autocorrectionDisabled()
                    .stokyInput()
            }
            Field(label: Messages.text("household.addEmail")) {
                TextField("", text: $new.email)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .stokyInput()
            }
            Field(label: Messages.text("household.addPassword"),
                  hint: Messages.text("household.addPasswordHint", ["min": PasswordRule.shortest])) {
                SecureField("", text: $new.password)
                    .textContentType(.newPassword)
                    .stokyInput()
            }
            Field(label: Messages.text("household.addRole")) {
                RadioGroup(choices: [
                    Choice(HouseholdRole.kitchen, HouseholdRole.kitchen.title, detail: Messages.text("household.roleKitchenHint")),
                    Choice(HouseholdRole.member, HouseholdRole.member.title, detail: Messages.text("household.roleMemberHint")),
                ], selection: $new.role, variant: .card)
            }
            if let failure { DangerBox(Messages.text(failure)) }
            Button(Messages.text(isWorking ? "household.addWorking" : "household.addSubmit"), action: add)
                .buttonStyle(.stoky())
                .disabled(isWorking || !new.canSend)
        }
        .padding(.top, Spacing.l)
    }

    private func add() {
        let member = new
        failure = nil
        isWorking = true
        Task {
            failure = await session.add(member)
            if failure == nil {
                new = NewMember()
                session.notices.done(.web("household.addDone", ["name": .string(member.name)]))
            }
            isWorking = false
        }
    }
}
