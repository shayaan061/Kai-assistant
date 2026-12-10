import AppKit
import SwiftUI
@preconcurrency import UserNotifications

@main
struct KaiApp: App {
    @NSApplicationDelegateAdaptor(KaiDelegate.self) private var delegate

    var body: some Scene {
        Window("Kai", id: "kai") {
            KaiWindow(store: delegate.store, onOpenMainWindow: delegate.setMainWindowAction)
                .frame(minWidth: 750, minHeight: 520)
                .environment(\.kaiPalette, delegate.appearance.palette)
                .tint(delegate.appearance.palette.accent)
                .preferredColorScheme(delegate.appearance.palette.scheme)
        }
        Settings {
            ThemeSettings(appearance: delegate.appearance)
        }
        .defaultSize(width: 1090, height: 730)
        .commands {
            CommandGroup(after: .windowArrangement) {
                Button("Kai Controls", action: delegate.toggleQuickChat)
                    .keyboardShortcut("k", modifiers: [.command, .shift])
            }
        }
    }
}

@MainActor
final class KaiDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    let store = Workspace()
    let appearance = KaiAppearance()
    private let quickAccess = QuickAccess()

    func applicationWillFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        quickAccess.install(store: store, appearance: appearance)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    func setMainWindowAction(_ action: @escaping () -> Void) {
        quickAccess.openMainWindow = action
    }

    func toggleQuickChat() {
        quickAccess.toggle()
    }
}

struct KaiMark: View {
    let size: CGFloat

    var body: some View {
        Group {
            if let icon = Bundle.main.url(forResource: "KaiMark", withExtension: "png"),
               let image = NSImage(contentsOf: icon) {
                Image(nsImage: image).resizable().scaledToFit()
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: size * 0.24)
                        .fill(Color(red: 0.21, green: 0.15, blue: 0.46))
                    Path { path in
                        path.move(to: CGPoint(x: size * 0.32, y: size * 0.31))
                        path.addLine(to: CGPoint(x: size * 0.32, y: size * 0.69))
                    }
                    .stroke(.white, style: StrokeStyle(lineWidth: size * 0.1, lineCap: .round))
                    Path { path in
                        path.move(to: CGPoint(x: size * 0.66, y: size * 0.31))
                        path.addLine(to: CGPoint(x: size * 0.45, y: size * 0.50))
                        path.addLine(to: CGPoint(x: size * 0.66, y: size * 0.69))
                    }
                    .stroke(
                        LinearGradient(
                            colors: [Color(red: 0.85, green: 0.97, blue: 1), Color(red: 0.66, green: 0.61, blue: 1)],
                            startPoint: .top, endPoint: .bottom
                        ),
                        style: StrokeStyle(lineWidth: size * 0.1, lineCap: .round, lineJoin: .round)
                    )
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

private enum UtilitySheet: String, Identifiable {
    case connections, memory, call, launcher, messages
    var id: Self { self }
}

struct KaiWindow: View {
    @Bindable var store: Workspace
    let onOpenMainWindow: (@escaping () -> Void) -> Void
    @State private var sidebar = NavigationSplitViewVisibility.all
    @State private var utility: UtilitySheet?
    @State private var scrollPosition: Int? = nil
    @State private var passphrase = ""
    @State private var outbound = OutboundDraft()
    @FocusState private var focusComposer: Bool
    @Environment(\.openURL) private var openURL
    @Environment(\.openWindow) private var openWindow
    @Environment(\.kaiPalette) private var palette
    @State private var offlineUnlock = false

    var body: some View {
        Group {
            if store.unlocked {
                workspace
            } else {
                locked
            }
        }
        .background(palette.background)
        .onAppear { onOpenMainWindow { openWindow(id: "kai") } }
        .onOpenURL { url in
            guard let name = AppLauncher.name(from: url) else { return }
            if let target = AppLauncher.find(name) {
                launchApp(target)
            } else {
                store.errorMessage = "No installed app named \(name) was found."
            }
        }
        .sheet(item: $store.appleCalendarDraft) { draft in
            AppleCalendarEditor(draft: draft) { title in
                store.messages.append(ChatMessage(role: .assistant, content: "Added \(title) to Apple Calendar."))
            }
        }
        .sheet(item: $utility) { sheet in
            switch sheet {
            case .connections: ConnectionsPanel(store: store)
            case .memory: MemoryPanel(store: store)
            case .call: CallPanel(store: store)
            case .launcher: LauncherPanel(requestLaunch: launchApp)
            case .messages: NativeMessages(store: store, draft: outbound)
            }
        }
        .alert("Kai", isPresented: Binding(
            get: { store.errorMessage != nil && utility == nil },
            set: { if !$0 { store.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { store.errorMessage = nil }
        } message: {
            Text(store.errorMessage ?? "")
        }
    }

    private var locked: some View {
        VStack(spacing: 16) {
            KaiMark(size: 64)
            Text("Sign in to Kai").font(.system(size: 33, weight: .semibold))
            Text("Open your chats, models, and memory on this Mac.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if let attempt = store.googleAttempt {
                Text("Match this code in your browser.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Text(attempt.code).font(.system(.title3, design: .monospaced).weight(.semibold))
                    .textSelection(.enabled)
                Button("Cancel") { store.cancelGoogleSignIn() }
            } else {
                Button("Sign in with Google") {
                    Task {
                        if let url = await store.beginGoogleSignIn() {
                            openURL(url)
                            await store.waitForGoogleSignIn()
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(store.busy)
                DisclosureGroup("Use local account", isExpanded: $offlineUnlock) {
                    VStack(spacing: 9) {
                        SecureField("Local passphrase", text: $passphrase)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit(unlock)
                        Button("Unlock Kai", action: unlock)
                            .disabled(store.busy || passphrase.isEmpty)
                    }
                    .padding(.top, 7)
                }
                .font(.callout)
                .foregroundStyle(.secondary)
            }
        }
        .frame(width: 330)
        .padding(32)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 23))
        .overlay { RoundedRectangle(cornerRadius: 23).strokeBorder(.quaternary) }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var workspace: some View {
        NavigationSplitView(columnVisibility: $sidebar) {
            history
                .navigationSplitViewColumnWidth(min: 185, ideal: 232, max: 315)
        } detail: {
            VStack(spacing: 0) {
                if store.messages.isEmpty {
                    welcome
                } else {
                    transcript
                }
                composer
            }
            .background(palette.background)
            .navigationTitle(store.title)
            .navigationSubtitle("Kai")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    modelMenu
                }
                ToolbarItemGroup(placement: .secondaryAction) {
                    Button("Memory", systemImage: "tray.full") { utility = .memory }
                    Button("Model Connections", systemImage: "switch.2") { utility = .connections }
                    Button("Place Call", systemImage: "phone") { utility = .call }
                    Button("App Launcher", systemImage: "square.grid.2x2") { utility = .launcher }
                    Button("Messages", systemImage: "paperplane") {
                        outbound = OutboundDraft()
                        utility = .messages
                    }
                    Link(destination: KaiClient.origin) {
                        Label("Open Web Integrations", systemImage: "safari")
                    }
                    SettingsLink { Label("Theme", systemImage: "paintpalette") }
                    Button("Lock Kai", systemImage: "lock") { Task { await store.lock() } }
                }
            }
        }
        .navigationSplitViewStyle(.balanced)
    }

    private var history: some View {
        List(selection: Binding(get: { store.selectedID }, set: { id in
            if id != store.selectedID { store.select(id) }
        })) {
            if !store.conversations.isEmpty {
                Section("Recent Chats") {
                    ForEach(store.conversations) { conversation in
                        Label(conversation.title, systemImage: "bubble.left")
                            .lineLimit(1)
                            .tag(conversation.id)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .top) {
            Button {
                store.select(nil)
                focusComposer = true
            } label: {
                Label("New Chat", systemImage: "square.and.pencil")
                    .font(.callout.weight(.semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.bordered)
            .keyboardShortcut("n", modifiers: .command)
            .padding(12)
        }
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 8) {
                KaiMark(size: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Kai").font(.callout.weight(.semibold))
                    Text("On this Mac").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    utility = .memory
                } label: {
                    Image(systemName: "tray.full")
                }
                .buttonStyle(.borderless)
                .help("Manage memory")
                .accessibilityLabel("Manage memory")
            }
            .padding(12)
        }
    }

    private var modelMenu: some View {
        Menu {
            if let options = store.modelOptions {
                ForEach(options.options) { option in
                    Button {
                        store.chooseModel(option.id)
                    } label: {
                        if option.id == store.selectedModel {
                            Label(option.label, systemImage: "checkmark")
                        } else {
                            Text(option.label)
                        }
                    }
                    .disabled(!option.available)
                }
            }
            Divider()
            Button("Refresh Models", systemImage: "arrow.clockwise") {
                Task { await store.reloadModels() }
            }
            .disabled(store.loadingModels)
            Button("Manage Connections", systemImage: "switch.2") { utility = .connections }
        } label: {
            Label(
                store.activeModel.map { $0.label } ?? "Choose Model",
                systemImage: store.activeModel?.local == false ? "cloud" : "cpu"
            )
        }
        .help("Select a local or connected model")
    }

    private var welcome: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                KaiMark(size: 56)
                Text("What’s on your mind?")
                    .font(.system(size: 38, weight: .semibold))
                    .tracking(-1.2)
                    .accessibilityAddTraits(.isHeader)
                Text("Start a conversation or tell Kai something to remember.")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                if let message = store.modelOptions?.localError, !message.isEmpty {
                    Label(message, systemImage: "info.circle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 10) {
                    starter("Explain an idea", icon: "lightbulb", prompt: "Help me understand ")
                    starter("Write a draft", icon: "pencil.line", prompt: "Help me write ")
                    starter("Save a memory", icon: "tray", prompt: "Remember that ")
                }
                .padding(.top, 10)
            }
            .frame(maxWidth: 660, alignment: .leading)
            .padding(.horizontal, 26)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 44)
        }
        .defaultScrollAnchor(.center)
    }

    private func starter(_ title: String, icon: String, prompt: String) -> some View {
        Button {
            store.draft = prompt
            focusComposer = true
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: icon).font(.title3).foregroundStyle(palette.accent)
                Text(title).font(.callout.weight(.medium))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.quaternary) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var transcript: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 25) {
                ForEach(Array(store.messages.enumerated()), id: \.offset) { _, message in
                    if message.role == .assistant {
                        HStack(alignment: .top, spacing: 12) {
                            KaiMark(size: 27)
                            MarkdownReply(source: message.content)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    } else {
                        Text(message.content)
                            .textSelection(.enabled)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(palette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 16))
                            .frame(maxWidth: .infinity, alignment: .trailing)
                            .padding(.leading, 44)
                    }
                }
                if store.sending {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text("Kai is thinking…").foregroundStyle(.secondary)
                    }
                    .font(.callout)
                }
                Color.clear.frame(height: 1).id(-1)
            }
            .frame(maxWidth: 705)
            .padding(25)
            .frame(maxWidth: .infinity)
            .scrollTargetLayout()
        }
        .scrollPosition(id: $scrollPosition, anchor: .bottom)
        .defaultScrollAnchor(.bottom)
        .onChange(of: store.messages.count) { _, _ in scrollPosition = -1 }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let model = store.activeModel, !model.local {
                Label(
                    store.memory?.enabled == true && store.memory?.shareWithCloud == true
                        ? "This model receives this chat, your name, and recent saved notes."
                        : "The selected cloud model receives this chat.",
                    systemImage: "cloud"
                )
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack(alignment: .center, spacing: 10) {
                TextField("Message Kai", text: $store.draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .lineLimit(1...6)
                    .focused($focusComposer)
                    .font(.body)
                    .kaiSubmit(sendDraft)
                Button(action: sendDraft) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.circle)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!store.canSend)
                .help("Return to send. Shift-Return for a new line.")
                .accessibilityLabel("Send message")
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 10)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
            .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(.quaternary) }
        }
        .frame(maxWidth: 705)
        .padding(.horizontal, 25)
        .padding(.top, 10)
        .padding(.bottom, 21)
        .frame(maxWidth: .infinity)
    }

    private func sendDraft() {
        guard store.canSend else { return }
        if let draftMessage = OutboundDraft.parse(store.draft) {
            outbound = draftMessage
            store.draft = ""
            utility = .messages
        } else {
            Task { await store.send() }
        }
    }

    private func launchApp(_ target: AppLauncher.Target) {
        Task {
            do {
                let app = try await AppLauncher.open(target)
                if app.isTerminated { store.errorMessage = "\(target.name) closed before it could open." }
            }
            catch { store.errorMessage = "Couldn’t open \(target.name)." }
        }
    }

    private func unlock() {
        guard !passphrase.isEmpty, !store.busy else { return }
        let entry = passphrase
        Task {
            await store.unlock(entry)
            if store.unlocked { passphrase = "" }
        }
    }
}

extension View {
    func kaiSubmit(_ send: @escaping () -> Void) -> some View {
        onKeyPress(keys: [.return], phases: .down) { press in
            let editor = NSApp.keyWindow?.firstResponder as? NSTextView
            if editor?.hasMarkedText() == true { return .ignored }
            if press.modifiers == .shift, let editor {
                editor.insertNewlineIgnoringFieldEditor(nil)
                return .handled
            }
            guard press.modifiers.isEmpty else { return .ignored }
            send()
            return .handled
        }
        .onSubmit(send)
    }
}
