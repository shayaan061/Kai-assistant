import AppKit
import SwiftUI

@MainActor
final class QuickAccess: NSObject, NSWindowDelegate {
    private var statusItem: NSStatusItem?
    private var panel: NSPanel?
    private var store: Workspace?
    private let chat = QuickChatState()
    private var screen: NSScreen?
    private var hoverTimer: Timer?
    private var localClickMonitor: Any?
    private var globalClickMonitor: Any?
    private var closing: Task<Void, Never>?
    private var enteredCameraAt: TimeInterval?
    private var leftChatAt: TimeInterval?
    private var pinned = false
    private var waitForPointerExit = false
    var openMainWindow: (() -> Void)?

    func install(store: Workspace, appearance: KaiAppearance) {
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
        screen = NSScreen.main
        panel = makePanel(store: store, appearance: appearance)
        resize(animated: false)
        let timer = Timer(timeInterval: 0.075, target: self, selector: #selector(checkPointer(_:)),
                          userInfo: nil, repeats: true)
        RunLoop.main.add(timer, forMode: .common)
        hoverTimer = timer
        NotificationCenter.default.addObserver(
            self, selector: #selector(displayChanged(_:)), name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(activeSpaceChanged(_:)), name: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil
        )
    }

    @objc func toggle() {
        if chat.isOpen && pinned {
            collapse()
        } else if chat.isOpen {
            pinned = true
            panel?.makeKeyAndOrderFront(nil)
            chat.presentation += 1
        } else {
            let pointer = NSEvent.mouseLocation
            let display = NSScreen.screens.first { $0.frame.contains(pointer) } ?? NSScreen.main
            expand(on: display, focus: true)
        }
    }

    private func expand(on display: NSScreen?, focus: Bool) {
        guard let panel else { return }
        if closing != nil { finishClosing() }
        screen = display
        pinned = focus
        leftChatAt = nil
        chat.isOpen = true
        monitorOutsideClicks()
        resize(animated: false)
        if focus {
            panel.makeKeyAndOrderFront(nil)
            chat.presentation += 1
        } else {
            panel.orderFrontRegardless()
        }
    }

    private func collapse(waitForExit: Bool = true, animated: Bool = true) {
        guard chat.isOpen || !animated else { return }
        waitForPointerExit = waitForExit
        enteredCameraAt = nil
        leftChatAt = nil
        pinned = false
        chat.isOpen = false
        if let localClickMonitor { NSEvent.removeMonitor(localClickMonitor) }
        if let globalClickMonitor { NSEvent.removeMonitor(globalClickMonitor) }
        localClickMonitor = nil
        globalClickMonitor = nil
        guard animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let panel, panel.isVisible else {
            finishClosing()
            return
        }

        panel.ignoresMouseEvents = true
        closing = Task { [weak self] in
            // Give SwiftUI time to render the last frame before hiding the window.
            try? await Task.sleep(for: .seconds(QuickChat.closeDuration + 0.04))
            if !Task.isCancelled { self?.finishClosing() }
        }
    }

    private func finishClosing() {
        closing?.cancel()
        closing = nil
        panel?.orderOut(nil)
        panel?.ignoresMouseEvents = false
        chat.showChat = false
        chat.showBriefing = false
    }

    private func monitorOutsideClicks() {
        let buttons: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: buttons) { [weak self] event in
            self?.dismissForClick(at: event.window?.convertPoint(toScreen: event.locationInWindow)
                                  ?? event.locationInWindow)
            return event
        }
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: buttons) { [weak self] event in
            MainActor.assumeIsolated {
                self?.dismissForClick(at: event.locationInWindow)
            }
        }
    }

    private func dismissForClick(at point: NSPoint) {
        guard chat.isOpen, let panel, !panel.frame.contains(point) else { return }
        if let button = statusItem?.button, let window = button.window,
           window.convertToScreen(button.convert(button.bounds, to: nil)).contains(point) { return }
        collapse()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        if chat.isOpen { pinned = true }
    }

    @objc private func checkPointer(_ timer: Timer) {
        trackPointer(at: NSEvent.mouseLocation, time: ProcessInfo.processInfo.systemUptime)
    }

    private func trackPointer(at pointer: NSPoint, time: TimeInterval) {
        if chat.isOpen && panel?.isVisible != true { collapse(waitForExit: false) }
        let cameraDisplay = NSScreen.screens.first { cameraArea(on: $0).contains(pointer) }
        if waitForPointerExit {
            if cameraDisplay == nil { waitForPointerExit = false }
            return
        }
        if chat.isOpen {
            guard !pinned else { return }
            let overChat = panel?.frame.insetBy(dx: -8, dy: -8).contains(pointer) == true
            if overChat || (cameraDisplay != nil && cameraDisplay == screen) {
                leftChatAt = nil
            } else {
                let departure = leftChatAt ?? time
                leftChatAt = departure
                if time - departure >= 0.35 { collapse(waitForExit: false) }
            }
        } else if let cameraDisplay {
            let arrival = enteredCameraAt ?? time
            enteredCameraAt = arrival
            if time - arrival >= 0.14 {
                enteredCameraAt = nil
                expand(on: cameraDisplay, focus: false)
            }
        } else {
            enteredCameraAt = nil
        }
    }

    private func cameraArea(on screen: NSScreen) -> NSRect {
        let frame = screen.frame
        let center = frame.midX
        let height = max(screen.safeAreaInsets.top, 26) + 14
        if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea,
           left.maxX < right.minX {
            return NSRect(x: left.maxX - 10, y: frame.maxY - height,
                          width: right.minX - left.maxX + 20, height: height + 1)
        }
        return NSRect(x: center - 75, y: frame.maxY - height, width: 150, height: height + 1)
    }

    @objc private func displayChanged(_ notification: Notification) {
        screen = panel?.screen ?? NSScreen.main
        resize(animated: false)
    }

    @objc private func activeSpaceChanged(_ notification: Notification) {
        enteredCameraAt = nil
        if chat.isOpen || closing != nil { collapse(waitForExit: false, animated: false) }
    }

    private func makePanel(store: Workspace, appearance: KaiAppearance) -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: QuickChat.Size.controls.dimensions),
            styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel], backing: .buffered, defer: false
        )
        panel.title = "Kai Quick Chat"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.animationBehavior = .none
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        panel.isMovable = false
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.delegate = self
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        let content = NSHostingView(rootView: QuickChat(
            store: store, chat: chat, appearance: appearance,
            collapse: { [weak self] in self?.collapse() },
            openKai: { [weak self] in
                self?.collapse()
                NSApp.activate()
                self?.openMainWindow?()
            },
            resize: { [weak self] in self?.resize() }
        ))
        content.sizingOptions = []
        panel.contentView = content
        return panel
    }

    private func resize(animated: Bool = true) {
        guard closing == nil, let panel, let screen = screen ?? NSScreen.main else { return }
        let size = chat.dimensions(unlocked: store?.unlocked == true)
        let top = min(screen.visibleFrame.maxY, screen.frame.maxY - screen.safeAreaInsets.top)
        let gap: CGFloat = screen.safeAreaInsets.top > 0 ? 0 : 3
        let frame = NSRect(x: screen.frame.midX - size.width / 2, y: top - size.height - gap,
                           width: size.width, height: size.height)
        guard panel.frame != frame else { return }
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.setFrame(frame, display: true, animate: animated && !reduceMotion)
    }
}

@MainActor @Observable
private final class QuickChatState {
    var draft = ""
    var reply: String?
    var failure: String?
    var request: UUID?
    var presentation = 0
    var isOpen = false
    var showChat = false
    var showBriefing = false
    var replyHeight: CGFloat = 0

    var expanded: Bool { reply != nil || failure != nil || request != nil }

    func size(unlocked: Bool) -> QuickChat.Size {
        if !showChat { return .controls }
        return unlocked && expanded ? .reply : .composer
    }

    func dimensions(unlocked: Bool) -> CGSize {
        let size = size(unlocked: unlocked)
        var dimensions = size.dimensions
        if size == .reply {
            dimensions.height = min(dimensions.height, max(132, ceil(replyHeight) + 76))
        }
        return dimensions
    }

    func clear() {
        draft = ""
        reply = nil
        failure = nil
        request = nil
        replyHeight = 0
    }
}

private struct QuickChat: View {
    static let closeDuration = 0.18

    enum Size: Equatable {
        case controls, composer, reply

        var dimensions: CGSize {
            switch self {
            case .controls: CGSize(width: 510, height: 277)
            case .composer: CGSize(width: 416, height: 78)
            case .reply: CGSize(width: 468, height: 302)
            }
        }
    }

    let store: Workspace
    @Bindable var chat: QuickChatState
    let appearance: KaiAppearance
    let collapse: () -> Void
    let openKai: () -> Void
    let resize: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focused: Bool
    @State private var media = QuickMediaState()

    private var size: Size { chat.size(unlocked: store.unlocked) }
    private let surface = UnevenRoundedRectangle(
        topLeadingRadius: 14, bottomLeadingRadius: 28, bottomTrailingRadius: 28, topTrailingRadius: 14
    )

    var body: some View {
        let palette = appearance.palette
        ZStack(alignment: .top) {
            if chat.isOpen {
                Group {
                    if chat.showChat { openChat }
                    else { controlPanel }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(palette.background, in: surface)
                .clipShape(surface)
                .overlay { surface.strokeBorder(.primary.opacity(0.15)).allowsHitTesting(false) }
                .transition(.scale(scale: 0.38, anchor: .top).combined(with: .opacity))
            }
        }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .animation(reduceMotion ? nil : (chat.isOpen ? .easeOut(duration: 0.24) : .easeIn(duration: Self.closeDuration)),
                       value: chat.isOpen)
            .environment(\.colorScheme, palette.scheme)
            .environment(\.kaiPalette, palette)
            .tint(palette.accent)
            .ignoresSafeArea()
            .onExitCommand(perform: collapse)
            .onChange(of: chat.presentation) { _, _ in focused = store.unlocked && chat.showChat }
            .onChange(of: chat.showChat) { _, showChat in focused = store.unlocked && showChat }
            .onChange(of: size) { _, _ in resize() }
            .onChange(of: chat.isOpen) { _, isOpen in
                if !isOpen { focused = false }
            }
            .onChange(of: store.unlocked) { _, unlocked in
                if !unlocked { chat.clear() }
                focused = unlocked && chat.isOpen && chat.showChat
            }
    }

    private var controlPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 9) {
                KaiMark(size: 26)
                Text("Controls").font(.headline)
                Spacer()
                Button {
                    chat.showBriefing.toggle()
                } label: {
                    Label("Today", systemImage: "calendar")
                        .font(.callout.weight(.semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(chat.showBriefing ? appearance.palette.accent : Color.primary)
                .help(chat.showBriefing ? "Back to controls" : "Open your daily briefing")
                .accessibilityAddTraits(chat.showBriefing ? .isSelected : [])
                Button {
                    chat.showBriefing = false
                    chat.showChat = true
                } label: {
                    Label("Chat", systemImage: "bubble.left")
                        .font(.callout.weight(.semibold))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(appearance.palette.accent.opacity(0.24), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Open Quick Chat")
                closeButton
            }
            ZStack(alignment: .top) {
                if chat.showBriefing {
                    QuickBriefing(agenda: store.agenda)
                        .transition(.opacity.combined(with: .offset(y: 6)))
                } else {
                    ScrollView {
                        HStack(alignment: .top, spacing: 12) {
                            QuickSoundControls().frame(maxWidth: .infinity, alignment: .leading)
                            QuickMediaControls(media: media).frame(width: 178)
                        }
                        .padding(.bottom, 1)
                    }
                    .defaultScrollAnchor(.top)
                    .transition(.opacity)
                }
            }
            .clipped()
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: chat.showBriefing)
        }
    }

    private var openChat: some View {
        VStack(alignment: .leading, spacing: 9) {
            if store.unlocked {
                if size == .reply {
                    ScrollView {
                        Group {
                            if let reply = chat.reply {
                                MarkdownReply(source: reply)
                            } else if let failure = chat.failure {
                                Text(failure).foregroundStyle(.red)
                            } else {
                                ProgressView("Kai is thinking…").controlSize(.small)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                            chat.replyHeight = height
                            resize()
                        }
                    }
                    .defaultScrollAnchor(.top)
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
                    controlsButton
                    closeButton
                }
                .padding(8)
                .background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 19))
            } else {
                HStack {
                    KaiMark(size: 28)
                    Button("Open Kai to sign in", action: openKai)
                    Spacer()
                    controlsButton
                    closeButton
                }
            }
        }
    }

    private var controlsButton: some View {
        Button {
            chat.showChat = false
        } label: {
            Label("Controls", systemImage: "slider.horizontal.3")
                .font(.caption.weight(.medium))
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .help("Back to controls")
        .accessibilityLabel("Back to controls")
    }

    private var closeButton: some View {
        Button(action: collapse) { Image(systemName: "chevron.up.circle") }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Collapse quick chat")
            .accessibilityLabel("Collapse quick chat")
    }

    private func send() {
        let input = chat.draft
        guard store.canSend(input) else { return }
        if OutboundDraft.parse(input) != nil {
            chat.reply = "Open the main Kai window to review and send messages."
            chat.failure = nil
            resize()
            return
        }
        let request = UUID()
        chat.request = request
        chat.draft = ""
        chat.reply = nil
        chat.failure = nil
        chat.replyHeight = 0
        let addsCalendarEvent = AppleCalendarDraft.isRequested(by: input)
        if addsCalendarEvent {
            collapse()
        } else if case .open = AppLauncher.request(in: input.trimmingCharacters(in: .whitespacesAndNewlines)) {
            collapse()
        } else {
            resize()
        }
        Task {
            do {
                let reply = try await store.submit(input)
                guard chat.request == request, store.unlocked else { return }
                chat.reply = reply
                if addsCalendarEvent { openKai() }
            } catch {
                guard chat.request == request, store.unlocked else { return }
                chat.failure = error.localizedDescription
                if chat.draft.isEmpty { chat.draft = input }
            }
            if chat.request == request { chat.request = nil }
        }
    }
}
