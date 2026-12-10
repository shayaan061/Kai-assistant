import Foundation
import Observation

@MainActor @Observable
final class Workspace {
    private let client = KaiClient()
    private let defaults = UserDefaults.standard
    let agenda = KaiAgenda()

    var unlocked = false
    var googleAttempt: DesktopSignIn?
    var busy = false
    var loadingModels = false
    var saving = false
    var sending = false
    var errorMessage: String?
    var draft = ""
    var conversations: [Conversation] = []
    var selectedID: Int?
    var messages: [ChatMessage] = []
    var modelOptions: ModelOptions?
    var selectedModel: String = ""
    var memory: Memory?
    var connections: [ModelConnection] = []
    var appleCalendarDraft: AppleCalendarDraft?

    private var selectionVersion = 0

    var activeModel: ModelOption? { modelOptions?.options.first { $0.id == selectedModel } }
    var title: String { conversations.first { $0.id == selectedID }?.title ?? "New Chat" }
    var canSend: Bool { canSend(draft) }

    func canSend(_ input: String) -> Bool {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        return unlocked && !sending && !text.isEmpty
            && (activeModel != nil || CalendarRequest(text) != nil || AppleCalendarDraft.isRequested(by: text)
                || AppLauncher.request(in: text) != nil || DayCommand(text) != nil)
    }

    func unlock(_ passphrase: String) async {
        guard !busy else { return }
        busy = true
        errorMessage = nil
        defer { busy = false }
        do {
            try await client.signIn(passphrase)
            unlocked = true
            await reload()
        } catch {
            report(error)
        }
    }

    func beginGoogleSignIn() async -> URL? {
        guard !busy else { return nil }
        errorMessage = nil
        busy = true
        do {
            let attempt = try await client.beginGoogleSignIn()
            googleAttempt = attempt
            return attempt.webURL
        } catch {
            busy = false
            report(error)
            return nil
        }
    }

    func waitForGoogleSignIn() async {
        guard let attempt = googleAttempt else { return }
        defer {
            if googleAttempt?.id == attempt.id { googleAttempt = nil }
            busy = false
        }
        do {
            while googleAttempt?.id == attempt.id && !Task.isCancelled {
                try await Task.sleep(for: .seconds(1))
                guard googleAttempt?.id == attempt.id else { return }
                if try await client.finishGoogleSignIn(attempt) {
                    unlocked = true
                    await reload()
                    return
                }
            }
        } catch {
            report(error)
        }
    }

    func cancelGoogleSignIn() {
        googleAttempt = nil
    }

    func lock() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            try await client.signOut()
            clearAccount()
        } catch {
            report(error)
        }
    }

    private func clearAccount() {
        unlocked = false
        conversations = []
        modelOptions = nil
        selectedModel = ""
        memory = nil
        connections = []
        select(nil)
    }

    func reload() async {
        async let history = client.history()
        async let models = client.models()
        async let notes = client.memory()
        async let saved = client.connections()

        do {
            conversations = try await history
            setModels(try await models)
            memory = try await notes
            connections = try await saved
        } catch {
            report(error)
        }
    }

    func reloadModels() async {
        guard !loadingModels else { return }
        loadingModels = true
        defer { loadingModels = false }
        do {
            setModels(try await client.models())
        } catch {
            report(error)
        }
    }

    private func setModels(_ options: ModelOptions) {
        modelOptions = options
        let preferred = defaults.string(forKey: "preferredModel")
        selectedModel = options.options.first { $0.id == preferred }?.id ?? options.default
    }

    func chooseModel(_ model: String) {
        selectedModel = model
        defaults.set(model, forKey: "preferredModel")
    }

    func select(_ id: Int?) {
        guard selectedID != id || id == nil else { return }
        selectionVersion += 1
        selectedID = id
        messages = conversations.first { $0.id == id }?.messages ?? []
        appleCalendarDraft = nil
        draft = ""
    }

    func send() async {
        guard canSend else { return }
        let input = draft
        let version = selectionVersion
        draft = ""
        do {
            _ = try await submit(input)
        } catch {
            if version == selectionVersion && draft.isEmpty { draft = input }
            errorMessage = error.localizedDescription
        }
    }

    func submit(_ input: String) async throws -> String {
        guard canSend(input) else {
            throw KaiError.requestFailed(400, "Kai isn’t ready to send this message.")
        }
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.count > 12_000 {
            throw KaiError.requestFailed(400, "Enter a message of up to 12,000 characters.")
        }
        sending = true
        errorMessage = nil
        defer { sending = false }

        let version = selectionVersion
        let conversation = conversations.first { $0.id == selectedID }
        let user = ChatMessage(role: .user, content: text)
        let pendingIndex = messages.count
        messages.append(user)

        do {
            if let command = DayCommand(text) {
                let reply = try await agenda.reply(to: command)
                if version == selectionVersion {
                    messages.append(ChatMessage(role: .assistant, content: reply))
                }
                return reply
            }
            if AppleCalendarDraft.isRequested(by: text) {
                appleCalendarDraft = AppleCalendarDraft(request: text)
                let reply = "Review the event details before saving to Apple Calendar."
                messages.append(ChatMessage(role: .assistant, content: reply))
                return reply
            }
            if let appRequest = AppLauncher.request(in: text) {
                let reply: String
                switch appRequest {
                case .open(let app): reply = await appLaunchReply(app)
                case .quit(let app): reply = await appQuitReply(app)
                }
                if version == selectionVersion {
                    messages.append(ChatMessage(role: .assistant, content: reply))
                }
                return reply
            }
            if let calendarRequest = CalendarRequest(text) {
                let reply = try await calendarReply(calendarRequest)
                if version == selectionVersion {
                    messages.append(ChatMessage(role: .assistant, content: reply))
                }
                return reply
            }
            if text.lowercased().hasPrefix("remember that ") {
                memory = try await client.updateMemory(
                    Mutation(action: "save", text: String(text.dropFirst("remember that ".count)))
                )
                if version == selectionVersion {
                    messages.append(ChatMessage(role: .assistant, content: "Saved to memory."))
                }
                return "Saved to memory."
            }

            let result = try await client.chat(text, model: selectedModel, conversationID: conversation?.id)
            guard unlocked else { throw CancellationError() }
            if let name = result.preferredName { memory?.preferredName = name }
            let reply = ChatMessage(role: .assistant, content: result.reply)
            let updated = Conversation(
                conversationId: result.conversationId, title: result.title,
                messages: (conversation?.messages ?? []) + [user, reply]
            )
            conversations.removeAll { $0.id == updated.id }
            conversations.insert(updated, at: 0)
            if version == selectionVersion {
                selectedID = updated.id
                messages.append(reply)
            }
            return result.reply
        } catch {
            if version == selectionVersion {
                if messages.indices.contains(pendingIndex), messages[pendingIndex] == user {
                    messages.remove(at: pendingIndex)
                }
            }
            if (error as? KaiError)?.isExpired == true { clearAccount() }
            throw error
        }
    }

    private func appQuitReply(_ name: String) async -> String {
        switch await AppLauncher.quit(name) {
        case .notRunning: "\(name) isn’t running."
        case .multipleInstances: "More than one copy of \(name) is running. Close the one you want from its menu."
        case .declined: "macOS didn’t accept the request to quit \(name)."
        case .requested: "I asked \(name) to quit. Check it for any save prompts."
        case .closed: "Closed \(name)."
        }
    }

    private func appLaunchReply(_ name: String) async -> String {
        guard let target = AppLauncher.find(name) else {
            return "I couldn’t find \(name) installed on this Mac."
        }
        do {
            let app = try await AppLauncher.open(target)
            if app.isTerminated { return "\(target.name) closed before I could open it." }
            if AppLauncher.hasForegroundWindow(app) { return "Opened \(target.name)." }
            return "\(target.name) is running, but I couldn’t confirm its window opened. Click its Dock icon to bring it forward."
        } catch {
            return "I couldn’t open \(target.name). macOS reported: \(error.localizedDescription)"
        }
    }

    private func calendarReply(_ request: CalendarRequest) async throws -> String {
        do {
            let calendar = try await client.calendar()
            if request == .access { return "Yes, I can access your connected Google Calendar." }
            let events = calendar.items?.prefix(8) ?? []
            return events.isEmpty
                ? "You have no upcoming events on your Google Calendar."
                : events.map(\.description).joined(separator: "\n\n")
        } catch KaiError.requestFailed(let status, _) where status == 401 || status == 403 {
            return "I need a Google connection with Calendar access. [Open Calendar in Kai](\(KaiClient.origin.absoluteString)/?integration=calendar) to connect or reconnect Google. Then use Google sign-in in Kai on this Mac."
        }
    }

    func reviewMessage(_ draft: OutboundDraft) async throws -> MessagePreview {
        try await client.reviewMessage(draft)
    }

    func sendMessage(_ ticket: String) async throws -> String {
        try await client.sendMessage(ticket)
    }

    func call(_ number: String) async -> Bool {
        await save {
            let result = try await self.client.call(number)
            self.messages.append(ChatMessage(role: .assistant, content: "Call started to \(result.phone)."))
        }
    }

    func changeMemory(_ mutation: Mutation) async {
        await save {
            self.memory = try await self.client.updateMemory(mutation)
        }
    }

    func saveConnection(_ form: ConnectionForm) async -> Bool {
        await save {
            self.connections = try await self.client.saveConnection(form)
            self.setModels(try await self.client.models())
        }
    }

    func removeConnection(_ id: Int) async {
        await save {
            self.connections = try await self.client.removeConnection(id)
            self.setModels(try await self.client.models())
        }
    }

    @discardableResult
    private func save(_ operation: () async throws -> Void) async -> Bool {
        guard !saving else { return false }
        saving = true
        errorMessage = nil
        defer { saving = false }
        do {
            try await operation()
            return true
        } catch {
            report(error)
            return false
        }
    }

    private func report(_ error: Error) {
        if (error as? KaiError)?.isExpired == true {
            clearAccount()
        }
        errorMessage = error.localizedDescription
    }
}

private enum CalendarRequest {
    case access, upcoming

    init?(_ text: String) {
        let access = #"^(?:please\s+)?(?:can (?:you|kai) (?:access|see|read|check|view)|do you have access to)\s+(?:my|the)\s+(?:google\s+)?calend[ae]r[.!?]*$"#
        let upcoming = #"^(?:please\s+)?(?:(?:show(?: me)?|list|check|(?:have|take) a look at|look at)\s+(?:my\s+)?(?:upcoming\s+)?(?:(?:google\s+)?calend[ae]r|events)(?:\s+events)?|what(?:['’]s| is)\s+on\s+my\s+(?:google\s+)?calend[ae]r)[.!?]*$"#
        let options: String.CompareOptions = [.regularExpression, .caseInsensitive]
        if text.range(of: access, options: options) != nil {
            self = .access
        } else if text.range(of: upcoming, options: options) != nil {
            self = .upcoming
        } else {
            return nil
        }
    }
}
