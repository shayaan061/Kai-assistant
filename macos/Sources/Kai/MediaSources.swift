import AppKit
import CoreAudio
import IOKit.hidsystem

struct MediaSource: Identifiable, Equatable {
    let id: pid_t
    let name: String
    let bundleID: String?

    @MainActor static func playing() -> [Self] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var property = address(kAudioHardwarePropertyProcessObjectList)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &property, 0, nil, &size) == noErr else { return [] }
        let stride = MemoryLayout<AudioObjectID>.stride
        guard Int(size) >= stride, Int(size) % stride == 0 else { return [] }
        var processes = [AudioObjectID](repeating: 0, count: Int(size) / stride)
        guard processes.withUnsafeMutableBytes({ bytes in
            AudioObjectGetPropertyData(system, &property, 0, nil, &size, bytes.baseAddress!)
        }) == noErr else { return [] }

        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && !$0.isTerminated }
        var sources: [Self] = []
        for process in processes.prefix(Int(size) / stride) {
            guard read(process, kAudioProcessPropertyIsRunningOutput, as: UInt32(0)) == 1,
                  let pid = read(process, kAudioProcessPropertyPID, as: pid_t(0)), pid > 0 else { continue }
            let helper = NSRunningApplication(processIdentifier: pid)
            let identifier = helper?.bundleIdentifier ?? bundleID(for: process)
            let app = apps.first { candidate in
                if candidate.processIdentifier == pid { return true }
                guard let bundle = candidate.bundleIdentifier, let identifier else { return false }
                return identifier == bundle || identifier.hasPrefix(bundle + ".")
            }
            if let app, let name = app.localizedName,
               !sources.contains(where: { $0.id == app.processIdentifier }) {
                sources.append(Self(id: app.processIdentifier, name: name, bundleID: app.bundleIdentifier))
            } else if app == nil, processName(pid) == "afplay" {
                sources.append(Self(id: pid, name: "Local audio file", bundleID: nil))
            }
        }
        return sources.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func bundleID(for process: AudioObjectID) -> String? {
        let reference = read(process, kAudioProcessPropertyBundleID, as: nil as Unmanaged<CFString>?)
        return (reference ?? nil)?.takeRetainedValue() as String?
    }

    private static func processName(_ pid: pid_t) -> String {
        var bytes = [CChar](repeating: 0, count: 256)
        let size = UInt32(bytes.count)
        guard proc_name(pid, &bytes, size) > 0 else { return "" }
        return String(decoding: bytes.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
    }

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    private static func read<Value>(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector, as initial: Value) -> Value? {
        var property = address(selector)
        var value = initial
        var size = UInt32(MemoryLayout<Value>.size)
        let status = withUnsafeMutableBytes(of: &value) {
            AudioObjectGetPropertyData(id, &property, 0, nil, &size, $0.baseAddress!)
        }
        return status == noErr ? value : nil
    }
}

struct MediaDetails: Equatable, Sendable {
    let title: String
    let subtitle: String
}

struct MediaTimeline: Decodable, Equatable, Sendable {
    let identity: String
    let position: Double
    let duration: Double
}

enum MediaTitle: Sendable {
    case music, spotify, quickTime, vlc, safari, chromium(String)

    init?(bundleID: String?) {
        switch bundleID {
        case "com.apple.Music": self = .music
        case "com.spotify.client": self = .spotify
        case "com.apple.QuickTimePlayerX": self = .quickTime
        case "org.videolan.vlc": self = .vlc
        case "com.apple.Safari": self = .safari
        case "com.google.Chrome", "com.brave.Browser", "com.microsoft.edgemac":
            guard let bundleID else { return nil }
            self = .chromium(bundleID)
        default: return nil
        }
    }

    var bundleID: String {
        switch self {
        case .music: "com.apple.Music"
        case .spotify: "com.spotify.client"
        case .quickTime: "com.apple.QuickTimePlayerX"
        case .vlc: "org.videolan.vlc"
        case .safari: "com.apple.Safari"
        case .chromium(let id): id
        }
    }

    var supportsTimeline: Bool {
        switch self {
        case .safari, .chromium: true
        default: false
        }
    }

    func timeline() async throws -> MediaTimeline? {
        let output = try await run(youtubeCommand(Self.timelineJavaScript()))
        switch output {
        case "unavailable": return nil
        case "no-tab": throw MediaControlError.noYouTubeTab
        case "": throw MediaControlError.noPlayer
        default:
            guard let timeline = try? JSONDecoder().decode(MediaTimeline.self, from: Data(output.utf8)),
                  timeline.position.isFinite, timeline.duration.isFinite, timeline.duration > 0 else {
                throw MediaControlError.invalidTimeline
            }
            return timeline
        }
    }

    func seek(to seconds: Double, in timeline: MediaTimeline) async throws {
        guard let action = Self.seekJavaScript(to: seconds, in: timeline),
              try await run(youtubeCommand(action)) == "ok" else {
            throw MediaControlError.timelineUnavailable
        }
    }

    static func seekJavaScript(to seconds: Double, in timeline: MediaTimeline) -> String? {
        guard seconds.isFinite, let identity = try? JSONEncoder().encode(timeline.identity) else { return nil }
        let target = min(max(seconds, 0), timeline.duration)
        return timelineJavaScript(
            seek: """
            if (identity !== \(String(decoding: identity, as: UTF8.self))) return 'unavailable';
            const target = \(target);
            for (let i = 0; i < video.seekable.length; i++) {
                if (target >= video.seekable.start(i) && target <= video.seekable.end(i)) {
                    video.currentTime = target;
                    return 'ok';
                }
            }
            return 'unavailable';
            """
        )
    }

    static func timelineJavaScript(seek: String? = nil) -> String {
        let read = "return JSON.stringify({ identity, position: video.currentTime, duration: video.duration });"
        return """
        (() => {
            const player = document.querySelector('ytd-reel-video-renderer[is-active]')
                ?? document.querySelector('#movie_player, #shorts-player');
            const video = player?.querySelector('video') ?? document.querySelector('video');
            if (!video?.currentSrc || document.querySelector('.ad-showing')
                || !Number.isFinite(video.currentTime) || !Number.isFinite(video.duration)
                || video.duration <= 0 || !video.seekable.length) return 'unavailable';
            const page = new URL(location.href);
            const identity = JSON.stringify([page.origin, page.pathname, page.searchParams.get('v'), video.currentSrc]);
            \(seek ?? read)
        })()
        """
    }

    func details() async throws -> MediaDetails? {
        let body: String
        switch self {
        case .music, .spotify:
            body = """
            if player state is stopped then return ""
            set trackName to name of current track
            set creator to ""
            try
                set creator to artist of current track as text
            end try
            return trackName & linefeed & creator
            """
        case .quickTime:
            body = """
            if (count of documents) is 0 then return ""
            return name of front document
            """
        case .vlc:
            body = "return name of current item"
        case .safari:
            body = youtubeTab(tab: "current tab of front window", title: "name")
        case .chromium:
            body = youtubeTab(tab: "active tab of front window", title: "title")
        }

        let response = try await run(body)
        guard !response.isEmpty, response != "missing value" else { return nil }
        let parts = response.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        let title = String(parts[0].prefix(200))
        switch self {
        case .safari, .chromium:
            return MediaDetails(title: title.replacingOccurrences(of: " - YouTube", with: ""),
                                subtitle: "YouTube · active tab")
        default:
            return MediaDetails(title: title, subtitle: parts.count == 2 ? String(parts[1].prefix(120)) : "")
        }
    }

    func supports(_ key: MediaKey) -> Bool {
        if case .quickTime = self { return key == .playPause }
        return true
    }

    func control(_ key: MediaKey) async throws {
        guard let script = command(for: key) else { throw MediaControlError.noTrack }
        switch try await run(script) {
        case "ok": return
        case "no-track": throw MediaControlError.noTrack
        case "no-tab": throw MediaControlError.noYouTubeTab
        default: throw MediaControlError.noPlayer
        }
    }

    func command(for key: MediaKey) -> String? {
        guard supports(key) else { return nil }
        switch self {
        case .music, .spotify:
            let command = switch key {
            case .previous: "previous track"
            case .playPause: "playpause"
            case .next: "next track"
            }
            return command + "\nreturn \"ok\""
        case .vlc:
            let command = switch key {
            case .previous: "previous"
            case .playPause: "play"
            case .next: "next"
            }
            return command + "\nreturn \"ok\""
        case .quickTime:
            return """
            if (count of documents) is 0 then return "no-track"
            if playing of front document then
                pause front document
            else
                play front document
            end if
            return "ok"
            """
        case .safari, .chromium:
            return youtubeCommand(key.youtubeAction)
        }
    }

    func youtubeCommand(_ action: String) -> String {
        let script = quotedJavaScript(action)
        if case .safari = self {
            return youtubeScript(tab: "current tab of front window",
                                 command: "do JavaScript \(script) in selectedTab")
        }
        return youtubeScript(tab: "active tab of front window",
                             command: "execute selectedTab javascript \(script)")
    }

    private func run(_ body: String) async throws -> String {
        let script = """
        if application id "\(bundleID)" is not running then return ""
        with timeout of 8 seconds
            tell application id "\(bundleID)"
                \(body)
            end tell
        end timeout
        """
        return try await Task.detached(priority: .utility) {
            let app = Process()
            let output = Pipe()
            let diagnostics = Pipe()
            app.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            app.arguments = ["-e", script]
            app.standardOutput = output
            app.standardError = diagnostics
            try app.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            let notes = String(decoding: diagnostics.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            app.waitUntilExit()
            guard app.terminationStatus == 0 else {
                let message = notes.trimmingCharacters(in: .whitespacesAndNewlines)
                if message.hasSuffix("(-1743)") { throw MediaControlError.automation }
                if supportsTimeline && (message.hasSuffix("(12)")
                    || message.localizedCaseInsensitiveContains("Allow JavaScript from Apple Events")
                    || message.localizedCaseInsensitiveContains("JavaScript through AppleScript")) {
                    throw MediaControlError.browserJavaScript
                }
                throw MediaControlError.playerRejected
            }
            return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        }.value
    }

    private func youtubeTab(tab: String, title: String) -> String {
        youtubeScript(tab: tab, command: "\(title) of selectedTab", otherwise: "")
    }

    private func youtubeScript(tab: String, command: String, otherwise: String = "no-tab") -> String {
        """
        if (count of windows) is 0 then return "\(otherwise)"
        set selectedTab to \(tab)
        set tabURL to URL of selectedTab
        if tabURL starts with "https://www.youtube.com/watch?" or tabURL starts with "https://www.youtube.com/shorts/" or tabURL starts with "https://music.youtube.com/watch?" then
            set resultValue to \(command)
            return resultValue
        end if
        return "\(otherwise)"
        """
    }

    private func quotedJavaScript(_ action: String) -> String {
        let expression = action.replacingOccurrences(of: "\n", with: " ")
        return "\"" + expression.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
}

enum MediaControlError: LocalizedError {
    case noPlayer, noTrack, noYouTubeTab, automation, browserJavaScript, playerRejected, mediaKeysUnavailable
    case playbackUnconfirmed, timelineUnavailable, invalidTimeline

    var errorDescription: String? {
        switch self {
        case .noPlayer: "The player is no longer open."
        case .noTrack: "This player has no track to play or skip to."
        case .noYouTubeTab: "Select the YouTube video tab in your browser first."
        case .automation: "Kai needs permission to control this player."
        case .browserJavaScript: "Your browser blocks direct playback control."
        case .playerRejected: "The player didn’t accept the playback command."
        case .mediaKeysUnavailable: "Enable media keys to control this player."
        case .playbackUnconfirmed: "Kai couldn’t confirm that playback paused."
        case .timelineUnavailable: "The current video doesn’t have a seekable timeline."
        case .invalidTimeline: "The browser didn’t return a usable playback time."
        }
    }
}

enum MediaKey: Sendable {
    case previous, playPause, next

    var youtubeAction: String {
        switch self {
        case .playPause:
            """
            (() => {
                const video = document.querySelector('video');
                if (!video) return 'no-track';
                if (video.paused) video.play().catch(() => {});
                else video.pause();
                return 'ok';
            })()
            """
        case .previous, .next:
            """
            (() => {
                const button = document.querySelector('.ytp-\(self == .next ? "next" : "prev")-button');
                if (!button || button.disabled || button.getAttribute('aria-disabled') === 'true'
                    || !button.getClientRects().length) return 'no-track';
                button.click();
                return 'ok';
            })()
            """
        }
    }

    var code: Int {
        switch self {
        case .previous: Int(NX_KEYTYPE_PREVIOUS)
        case .playPause: Int(NX_KEYTYPE_PLAY)
        case .next: Int(NX_KEYTYPE_NEXT)
        }
    }

    func event(keyDown: Bool) -> NSEvent? {
        let state = keyDown ? 0x0a : 0x0b
        return NSEvent.otherEvent(with: .systemDefined, location: .zero,
                                 modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                 windowNumber: 0, context: nil, subtype: Int16(NX_SUBTYPE_AUX_CONTROL_BUTTONS),
                                 data1: (code << 16) | (state << 8), data2: -1)
    }

    @MainActor func send() throws {
        guard CGPreflightPostEventAccess(),
              let down = event(keyDown: true)?.cgEvent, let up = event(keyDown: false)?.cgEvent else {
            throw MediaControlError.mediaKeysUnavailable
        }
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }
}
