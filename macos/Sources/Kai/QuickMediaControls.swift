import AppKit
import SwiftUI

@MainActor @Observable
final class QuickMediaState {
    private(set) var sources: [MediaSource] = []
    private(set) var menuSources: [MediaSource] = []
    private(set) var source: MediaSource?
    private(set) var details: MediaDetails?
    private(set) var timeline: MediaTimeline?
    private(set) var timelineError: String?
    private(set) var timelineNeedsAutomation = false
    private(set) var loadingTimeline = false
    private(set) var keysAllowed = CGPreflightPostEventAccess()
    private(set) var loadingTitle = false
    private(set) var changingPlayback = false
    private(set) var error: String?
    private(set) var playbackIssue: MediaControlError?
    private(set) var useSystemKeys = UserDefaults.standard.bool(forKey: "kaiUseSystemMediaKeys")
    private var lastFetch = Date.distantPast
    private var tracksTimeline = false
    private var seeking = false
    private var chosenSource: pid_t?
    private var trackedPlayers = Set(UserDefaults.standard.stringArray(forKey: "kaiMediaTitlePlayers") ?? [])

    var playing: Bool { source.map { sources.contains($0) } ?? false }
    var canReadTitle: Bool { MediaTitle(bundleID: source?.bundleID) != nil }
    var canShowTimeline: Bool { MediaTitle(bundleID: source?.bundleID)?.supportsTimeline == true }
    var controlsPlayerDirectly: Bool { canReadTitle && !useSystemKeys }
    var needsMediaKeyAccess: Bool { !controlsPlayerDirectly && !keysAllowed }

    func refresh() async {
        refreshKeyAccess()
        let found = MediaSource.playing()
        if sources != found { sources = found }
        let supported = NSWorkspace.shared.runningApplications.compactMap { app -> MediaSource? in
            guard app.activationPolicy == .regular, !app.isTerminated,
                  MediaTitle(bundleID: app.bundleIdentifier) != nil, let name = app.localizedName,
                  !found.contains(where: { $0.id == app.processIdentifier }) else { return nil }
            return MediaSource(id: app.processIdentifier, name: name, bundleID: app.bundleIdentifier)
        }
        let choices = found + supported
        if menuSources != choices { menuSources = choices }
        if let chosenSource, !choices.contains(where: { $0.id == chosenSource }) { self.chosenSource = nil }
        if chosenSource == nil {
            if let first = found.first {
                if source.map({ !found.contains($0) }) ?? true { display(first) }
            } else if let source, NSRunningApplication(processIdentifier: source.id)?.isTerminated != false {
                display(nil)
            }
        }
        if let id = source?.bundleID, trackedPlayers.contains(id), Date().timeIntervalSince(lastFetch) >= 3 {
            await fetchTitle()
        }
        if tracksTimeline { await loadTimeline() }
    }

    func select(_ player: MediaSource?) {
        chosenSource = player?.id
        display(player ?? sources.first)
    }

    private func display(_ player: MediaSource?) {
        guard source != player else { return }
        source = player
        details = nil
        timeline = nil
        timelineError = nil
        timelineNeedsAutomation = false
        tracksTimeline = false
        error = nil
        playbackIssue = nil
        lastFetch = .distantPast
    }

    func refreshKeyAccess() {
        keysAllowed = CGPreflightPostEventAccess()
    }

    func setSystemKeys(_ enabled: Bool) {
        useSystemKeys = enabled
        UserDefaults.standard.set(enabled, forKey: "kaiUseSystemMediaKeys")
        playbackIssue = nil
        error = nil
    }

    func openAccessibilitySettings() {
        keysAllowed = CGRequestPostEventAccess()
        if !keysAllowed { openPrivacySettings("Accessibility") }
    }

    func openAutomationSettings() {
        openPrivacySettings("Automation")
    }

    private func openPrivacySettings(_ pane: String) {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(pane)")!
        if !NSWorkspace.shared.open(url) {
            error = "Open Privacy & Security → \(pane) in System Settings."
        }
    }

    func canControl(_ key: MediaKey) -> Bool {
        guard !changingPlayback else { return false }
        if controlsPlayerDirectly, let provider = MediaTitle(bundleID: source?.bundleID) {
            return provider.supports(key)
        }
        return keysAllowed
    }

    func control(_ key: MediaKey) async {
        guard canControl(key) else { return }
        changingPlayback = true
        error = nil
        playbackIssue = nil
        defer { changingPlayback = false }
        let player = source
        do {
            if controlsPlayerDirectly, let provider = MediaTitle(bundleID: player?.bundleID) {
                try await provider.control(key)
            } else {
                try key.send()
                if key == .playPause, let player, playing {
                    // Core Audio may keep an output active briefly after a player pauses.
                    for _ in 0..<6 {
                        try await Task.sleep(for: .milliseconds(250))
                        if !MediaSource.playing().contains(player) { break }
                    }
                    if player == source, MediaSource.playing().contains(player) {
                        playbackIssue = .playbackUnconfirmed
                    }
                }
            }
            lastFetch = .distantPast
            await refresh()
        } catch {
            guard player == source else { return }
            refreshKeyAccess()
            playbackIssue = error as? MediaControlError ?? .playerRejected
        }
    }

    func fetchTitle() async {
        guard !loadingTitle, let player = source, let provider = MediaTitle(bundleID: player.bundleID) else { return }
        loadingTitle = true
        lastFetch = .now
        defer { loadingTitle = false }
        do {
            let result = try await provider.details()
            trackedPlayers.insert(provider.bundleID)
            UserDefaults.standard.set(trackedPlayers.sorted(), forKey: "kaiMediaTitlePlayers")
            if source == player {
                details = result
                error = nil
            }
        } catch {
            trackedPlayers.remove(provider.bundleID)
            UserDefaults.standard.set(trackedPlayers.sorted(), forKey: "kaiMediaTitlePlayers")
            if source == player {
                details = nil
                self.error = error.localizedDescription
                if case .automation? = error as? MediaControlError, playbackIssue == nil {
                    playbackIssue = .automation
                    self.error = nil
                }
            }
        }
    }
    func loadTimeline() async {
        guard !loadingTimeline, !seeking, let player = source,
              let provider = MediaTitle(bundleID: player.bundleID), provider.supportsTimeline else { return }
        loadingTimeline = true
        timelineNeedsAutomation = false
        defer { loadingTimeline = false }
        do {
            let result = try await provider.timeline()
            guard player == source, !seeking else { return }
            timeline = result
            tracksTimeline = true
            timelineError = result == nil ? "This video’s timeline is unavailable. Try again after the video starts." : nil
        } catch {
            guard player == source, !seeking else { return }
            timeline = nil
            tracksTimeline = false
            switch error as? MediaControlError {
            case .automation:
                timelineNeedsAutomation = true
                timelineError = "Allow Kai to control \(player.name) under Automation."
            case .browserJavaScript:
                timelineError = "This browser profile blocks the timeline. Check Allow JavaScript from Apple Events in the video’s window."
            default:
                timelineError = error.localizedDescription
            }
        }
    }

    func seek(to position: Double, in snapshot: MediaTimeline) async {
        guard !seeking, timeline?.identity == snapshot.identity, let player = source,
              let provider = MediaTitle(bundleID: player.bundleID) else { return }
        seeking = true
        defer { seeking = false }
        do {
            try await provider.seek(to: position, in: snapshot)
            guard player == source else { return }
            timeline = MediaTimeline(identity: snapshot.identity, position: position, duration: snapshot.duration)
            timelineError = nil
        } catch {
            guard player == source else { return }
            timelineError = error.localizedDescription
        }
    }
}

struct QuickMediaControls: View {
    let media: QuickMediaState
    @Environment(\.kaiPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Now Playing")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Menu {
                    if !media.menuSources.isEmpty {
                        Button("Automatic") { media.select(nil) }
                        ForEach(media.menuSources) { source in
                            Button(source.name) { media.select(source) }
                        }
                        Divider()
                    }
                    if media.useSystemKeys {
                        Button("Use direct player controls") { media.setSystemKeys(false) }
                    } else {
                        Button("Use Mac media keys") { media.setSystemKeys(true) }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .help("Audio sources and playback options")
                .accessibilityLabel("Audio sources and playback options")
            }
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    playerIcon
                    VStack(alignment: .leading, spacing: 2) {
                        Text(media.details?.title ?? media.source?.name ?? "No audio playing")
                            .font(.callout.weight(.semibold))
                            .lineLimit(2)
                        if media.useSystemKeys {
                            Text("Mac media keys")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else if let source = media.source {
                            let subtitle = media.details?.subtitle
                            Text(subtitle.flatMap { $0.isEmpty ? nil : $0 }
                                 ?? (media.details != nil ? source.name : (media.playing ? "Audio active" : "Paused")))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
                HStack {
                    key(.previous, icon: "backward.fill", title: "Previous")
                    Spacer()
                    key(.playPause, icon: media.playing ? "pause.fill" : "play.fill", title: "Play or pause")
                    Spacer()
                    key(.next, icon: "forward.fill", title: "Next")
                }
                if let timeline = media.timeline {
                    MediaTimelineSlider(timeline: timeline) { position, snapshot in
                        Task { await media.seek(to: position, in: snapshot) }
                    }
                    .id(timeline.identity)
                } else if media.canShowTimeline {
                    Button(media.loadingTimeline ? "Loading timeline…" : "Show timeline") {
                        Task { await media.loadTimeline() }
                    }
                    .font(.caption2)
                    .disabled(media.loadingTimeline)
                }
                if let timelineError = media.timelineError {
                    Text(timelineError).font(.caption2).foregroundStyle(.secondary)
                    if media.timelineNeedsAutomation {
                        Button("Open Automation Settings", action: media.openAutomationSettings)
                            .font(.caption2)
                    }
                }
                if media.needsMediaKeyAccess {
                    Button("Open Accessibility Settings", action: media.openAccessibilitySettings)
                        .font(.caption2)
                } else if let issue = media.playbackIssue {
                    Text(issue.localizedDescription).font(.caption2).foregroundStyle(.secondary)
                    if media.controlsPlayerDirectly {
                        if case .automation = issue {
                            Button("Open Automation Settings", action: media.openAutomationSettings).font(.caption2)
                        }
                        Button("Use Mac media keys") { media.setSystemKeys(true) }.font(.caption2)
                    }
                } else if media.canReadTitle && media.details == nil && !media.useSystemKeys {
                    Button(media.loadingTitle ? "Reading title…" : "Show title") {
                        Task { await media.fetchTitle() }
                    }
                    .font(.caption2)
                    .disabled(media.loadingTitle)
                }
                if let error = media.error {
                    Text(error).font(.caption2).foregroundStyle(.secondary)
                }
            }
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 14))
        }
        .controlSize(.small)
        .task {
            while !Task.isCancelled {
                await media.refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    @ViewBuilder private var playerIcon: some View {
        let icon = media.source.flatMap { NSRunningApplication(processIdentifier: $0.id)?.icon }
        Group {
            if let icon {
                Image(nsImage: icon).resizable().scaledToFit()
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(palette.accent)
            }
        }
        .frame(width: 36, height: 36)
        .background(palette.accent.opacity(0.13), in: RoundedRectangle(cornerRadius: 9))
        .accessibilityHidden(true)
    }

    private func key(_ key: MediaKey, icon: String, title: String) -> some View {
        Button {
            Task { await media.control(key) }
        } label: {
            Image(systemName: icon).font(.system(size: 15, weight: .semibold))
                .frame(width: 34, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!media.canControl(key))
        .help(media.controlsPlayerDirectly ? "\(title) in the selected player" : "\(title) using the Mac’s media controls")
        .accessibilityLabel(title)
    }
}

private struct MediaTimelineSlider: View {
    let timeline: MediaTimeline
    let seek: (Double, MediaTimeline) -> Void
    @State private var dragPosition: Double?

    var body: some View {
        VStack(spacing: 2) {
            Slider(
                value: Binding(
                    get: { min(max(dragPosition ?? timeline.position, 0), timeline.duration) },
                    set: { position in
                        if dragPosition != nil { dragPosition = position }
                        else { seek(position, timeline) }
                    }
                ),
                in: 0...timeline.duration,
                onEditingChanged: { editing in
                    if editing {
                        dragPosition = timeline.position
                    } else if let position = dragPosition {
                        dragPosition = nil
                        if position != timeline.position { seek(position, timeline) }
                    }
                }
            )
            .accessibilityLabel("Playback position")
            .accessibilityValue(time(dragPosition ?? timeline.position))
            HStack {
                Text(time(dragPosition ?? timeline.position))
                Spacer()
                Text(time(timeline.duration))
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
        }
    }

    private func time(_ seconds: Double) -> String {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = seconds >= 3600 ? [.hour, .minute, .second] : [.minute, .second]
        formatter.zeroFormattingBehavior = .pad
        return formatter.string(from: seconds.rounded(.down)) ?? "0:00"
    }
}
