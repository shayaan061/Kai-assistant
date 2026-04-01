import AppKit
import SwiftUI

@MainActor
final class QuickAccess: NSObject {
    private var statusItem: NSStatusItem?
    private var panel: NSPanel?
    private var store: Workspace?
    private let chat = QuickChatState()
    private var screen: NSScreen?
    var openMainWindow: (() -> Void)?

    func install(store: Workspace) {
        guard statusItem == nil else { return }
        self.store = store
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: "bubble.left", accessibilityDescription: "Kai quick chat")
        item.button?.title = "Kai"
        item.button?.imagePosition = .imageLeading
        item.button?.toolTip = "Open Kai quick chat"
        item.button?.target = self
        item.button?.action = #selector(toggle)
        statusItem = item
    }

    @objc func toggle() {
        if let panel, panel.isVisible {
            panel.orderOut(nil)
            return
        }
        guard let store else { return }
        if panel == nil { panel = makePanel(store: store) }
        let pointer = NSEvent.mouseLocation
        screen = NSScreen.screens.first { $0.frame.contains(pointer) } ?? NSScreen.main
        resize(expanded: store.unlocked && chat.expanded)
        panel?.makeKeyAndOrderFront(nil)
        chat.presentation += 1
    }

    private func makePanel(store: Workspace) -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: QuickChat.width, height: QuickChat.compactHeight),
            styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel], backing: .buffered, defer: false
        )
        panel.title = "Kai Quick Chat"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        panel.isMovable = false
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        let content = NSHostingView(rootView: QuickChat(
            store: store, chat: chat,
            hide: { [weak panel] in panel?.orderOut(nil) },
            openKai: { [weak self, weak panel] in
                panel?.orderOut(nil)
                NSApp.activate()
                self?.openMainWindow?()
            },
            resize: { [weak self] expanded in self?.resize(expanded: expanded) }
        ))
        content.sizingOptions = []
        panel.contentView = content
        return panel
    }

    private func resize(expanded: Bool) {
        guard let panel, let screen = screen ?? NSScreen.main else { return }
        let height = expanded ? QuickChat.expandedHeight : QuickChat.compactHeight
        let top = min(screen.visibleFrame.maxY, screen.frame.maxY - screen.safeAreaInsets.top)
        panel.setFrame(
            NSRect(x: screen.frame.midX - QuickChat.width / 2, y: top - height - 6,
                   width: QuickChat.width, height: height),
            display: true
        )
    }
}

@MainActor @Observable
private final class QuickChatState {
    var draft = ""
    var reply: String?
    var failure: String?
    var request: UUID?
    var presentation = 0

    var expanded: Bool { reply != nil || failure != nil || request != nil }

    func clear() {
        draft = ""
        reply = nil
        failure = nil
        request = nil
    }
}

private struct QuickChat: View {
    static let width: CGFloat = 440
    static let compactHeight: CGFloat = 78
    static let expandedHeight: CGFloat = 300

    let store: Workspace
    @Bindable var chat: QuickChatState
    let hide: () -> Void
    let openKai: () -> Void
    let resize: (Bool) -> Void
    @FocusState private var focused: Bool

    private var expanded: Bool { store.unlocked && chat.expanded }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if store.unlocked {
                if expanded {
                    ScrollView {
                        if let reply = chat.reply {
                            MarkdownReply(source: reply)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        } else if let failure = chat.failure {
                            Text(failure).foregroundStyle(.red)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        } else {
                            ProgressView("Kai is thinking…")
                                .controlSize(.small)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .defaultScrollAnchor(.top)
                    Divider()
                }
                HStack(spacing: 10) {
                    KaiMark(size: 25)
                    TextField("Ask Kai", text: $chat.draft, axis: .vertical)
                        .textFieldStyle(.plain)
                        .lineLimit(1...2)
                        .focused($focused)
                        .kaiSubmit(send)
                    Button(action: send) {
                        Image(systemName: "arrow.up")
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.circle)
                    .disabled(!store.canSend(chat.draft))
                    .accessibilityLabel("Send message")
                    closeButton
                }
            } else {
                HStack {
                    KaiMark(size: 28)
                    Button("Open Kai to sign in", action: openKai)
                    Spacer()
                    closeButton
                }
            }
        }
        .padding(15)
        .frame(width: Self.width, height: expanded ? Self.expandedHeight : Self.compactHeight)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22))
        .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(.quaternary) }
        .tint(KaiStyle.accent)
        .ignoresSafeArea()
        .onExitCommand(perform: hide)
        .onChange(of: chat.presentation, initial: true) { _, _ in focused = store.unlocked }
        .onChange(of: expanded) { _, value in resize(value) }
        .onChange(of: store.unlocked) { _, unlocked in
            if !unlocked { chat.clear() }
            focused = unlocked
        }
    }

    private var closeButton: some View {
        Button(action: hide) { Image(systemName: "xmark.circle.fill") }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Close quick chat")
            .accessibilityLabel("Close quick chat")
    }

    private func send() {
        let input = chat.draft
        guard store.canSend(input) else { return }
        if OutboundDraft.parse(input) != nil {
            chat.reply = "Open the main Kai window to review and send messages."
            chat.failure = nil
            resize(true)
            return
        }
        let request = UUID()
        chat.request = request
        chat.draft = ""
        chat.reply = nil
        chat.failure = nil
        resize(true)
        Task {
            do {
                let reply = try await store.submit(input)
                guard chat.request == request, store.unlocked else { return }
                chat.reply = reply
            } catch {
                guard chat.request == request, store.unlocked else { return }
                chat.failure = error.localizedDescription
                if chat.draft.isEmpty { chat.draft = input }
            }
            if chat.request == request { chat.request = nil }
        }
    }
}
