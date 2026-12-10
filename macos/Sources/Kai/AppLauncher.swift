import AppKit
import ApplicationServices
import SwiftUI
import UniformTypeIdentifiers

@MainActor
enum AppLauncher {
    struct Target: Identifiable {
        let name: String
        let url: URL
        var id: URL { url }
    }

    enum Request {
        case open(String)
        case quit(String)
    }

    enum QuitResult {
        case notRunning, multipleInstances, declined, requested, closed
    }

    private static let favorites: [(name: String, bundle: String)] = [
        ("WhatsApp", "net.whatsapp.WhatsApp"),
        ("Safari", "com.apple.Safari"),
        ("Notes", "com.apple.Notes"),
        ("Calendar", "com.apple.iCal"),
        ("Contacts", "com.apple.AddressBook"),
        ("Visual Studio Code", "com.microsoft.VSCode"),
        ("Google Chrome", "com.google.Chrome"),
        ("Finder", "com.apple.finder"),
    ]

    private static let aliases: [String: String] = [
        "whats app": "WhatsApp", "whatspp": "WhatsApp", "whastapp": "WhatsApp",
        "whatsapp desktop": "WhatsApp", "vs code": "Visual Studio Code",
        "vscode": "Visual Studio Code", "chrome": "Google Chrome", "brave": "Brave Browser",
        "edge": "Microsoft Edge", "teams": "Microsoft Teams", "word": "Microsoft Word",
        "excel": "Microsoft Excel", "powerpoint": "Microsoft PowerPoint",
    ]
    private static let knownApps = Set(favorites.map(\.name) + Array(aliases.values) + [
        "Calculator", "Music", "Messages", "Mail", "Photos", "Spotify", "Terminal", "Reminders", "Kai",
    ])
    private static let appRequest = try? NSRegularExpression(
        pattern: #"^(?:please\s+)?(?:(?:can|could|would|will)\s+(?:you|u)\s+(?:please\s+)?)?(open(?:\s+up)?|launch|start|bring\s+up|close|quit|exit)\s+(?:the\s+)?(.+?)(\s+app)?(?:\s+for me)?(?:,?\s+please)?[.!?]*$"#,
        options: .caseInsensitive
    )

    static var suggestedApps: [Target] {
        favorites.compactMap { app in
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundle)
                .map { Target(name: app.name, url: $0) }
        }
    }

    static func name(from request: URL) -> String? {
        guard let link = URLComponents(url: request, resolvingAgainstBaseURL: false),
              link.scheme == "kai", link.host == "open-app", link.path.isEmpty,
              link.user == nil, link.password == nil, link.port == nil, link.fragment == nil,
              let items = link.queryItems, items.count == 1, items[0].name == "name",
              let value = items[0].value else { return nil }
        return validated(value)
    }

    static func request(in text: String) -> Request? {
        guard let match = appRequest?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let verb = Range(match.range(at: 1), in: text),
              let name = Range(match.range(at: 2), in: text),
              let app = validated(String(text[name])) else { return nil }
        let action = text[verb].lowercased()
        let quitting = action == "close" || action == "quit" || action == "exit"
        let canonical = aliases[normalized(app)] ?? knownApps.first { normalized($0) == normalized(app) }
        guard canonical != nil || match.range(at: 3).location != NSNotFound || action == "launch"
                || (quitting && !runningApps(named: app).isEmpty) || find(app) != nil else { return nil }
        return quitting ? .quit(canonical ?? app) : .open(canonical ?? app)
    }

    private static func runningApps(named name: String) -> [NSRunningApplication] {
        let query = normalized(aliases[normalized(name)] ?? name)
        let candidates = NSWorkspace.shared.runningApplications.filter { !$0.isTerminated && $0.activationPolicy == .regular }
        let exact = candidates.filter { app in
            if let url = app.bundleURL, installedApp(at: url, matching: query) != nil { return true }
            return app.localizedName.map(normalized) == query
        }
        if !exact.isEmpty { return exact }
        guard let target = find(name), let identifier = Bundle(url: target.url)?.bundleIdentifier else { return [] }
        return candidates.filter { $0.bundleIdentifier == identifier }
    }

    static func quit(_ name: String) async -> QuitResult {
        let matches = runningApps(named: name)
        guard !matches.isEmpty else { return .notRunning }
        guard let app = matches.first(where: { $0.processIdentifier == NSRunningApplication.current.processIdentifier })
            ?? (matches.count == 1 ? matches.first : nil) else { return .multipleInstances }
        guard app.terminate() else { return app.isTerminated ? .closed : .declined }
        for _ in 0..<20 {
            if app.isTerminated { return .closed }
            try? await Task.sleep(for: .milliseconds(100))
            if Task.isCancelled { break }
        }
        return app.isTerminated ? .closed : .requested
    }

    static func find(_ name: String) -> Target? {
        guard let valid = validated(name) else { return nil }
        let query = normalized(aliases[normalized(valid)] ?? valid)
        if let exact = findExact(query) { return exact }
        guard let corrected = closestKnownApp(to: query) else { return nil }
        return findExact(normalized(corrected))
    }

    private static func findExact(_ query: String) -> Target? {
        if let installed = suggestedApps.first(where: { normalized($0.name) == query }) {
            return installed
        }

        let directories = ["/Applications", "/System/Applications", "/System/Library/CoreServices",
                           FileManager.default.homeDirectoryForCurrentUser.appending(path: "Applications").path]
        for directory in directories {
            let root = URL(fileURLWithPath: directory, isDirectory: true)
            guard let entries = FileManager.default.enumerator(
                at: root, includingPropertiesForKeys: nil, options: [.skipsPackageDescendants, .skipsHiddenFiles]
            ) else { continue }
            for case let entry as URL in entries where entry.pathExtension.lowercased() == "app" {
                entries.skipDescendants()
                if let target = installedApp(at: entry, matching: query) { return target }
            }
        }
        return nil
    }

    private static func closestKnownApp(to query: String) -> String? {
        let input = Array(query)
        guard input.count >= 5 else { return nil }
        let matches = knownApps.compactMap { name -> (name: String, distance: Int)? in
            let candidate = Array(normalized(name))
            let limit = min(input.count, candidate.count) >= 8 ? 2 : 1
            guard candidate.count >= 5, input.first == candidate.first,
                  abs(input.count - candidate.count) <= limit else { return nil }
            let distance = spellingDistance(input, candidate)
            return distance <= limit ? (name, distance) : nil
        }
        guard let best = matches.min(by: { $0.distance < $1.distance }),
              matches.filter({ $0.distance == best.distance }).count == 1 else { return nil }
        return best.name
    }

    private static func spellingDistance(_ input: [Character], _ candidate: [Character]) -> Int {
        var rows = [Array(0...candidate.count)]
        for (index, letter) in input.enumerated() {
            let previous = rows[index]
            var row = [index + 1]
            for (column, other) in candidate.enumerated() {
                let cost = letter == other ? 0 : 1
                var best = min(row[column] + 1, previous[column + 1] + 1, previous[column] + cost)
                if index > 0, column > 0, letter == candidate[column - 1], other == input[index - 1] {
                    best = min(best, rows[index - 1][column - 1] + 1)
                }
                row.append(best)
            }
            rows.append(row)
        }
        return rows[input.count][candidate.count]
    }

    static func installedApp(at url: URL, matching query: String? = nil) -> Target? {
        guard url.isFileURL, url.pathExtension.lowercased() == "app", let bundle = Bundle(url: url),
              bundle.object(forInfoDictionaryKey: "CFBundlePackageType") as? String == "APPL" else { return nil }
        let file = url.deletingPathExtension().lastPathComponent
        let bundleName = bundle.object(forInfoDictionaryKey: "CFBundleName") as? String
        let displayName = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
        if let query, ![file, bundleName, displayName].compactMap({ $0 }).contains(where: { normalized($0) == query }) {
            return nil
        }
        return Target(name: displayName ?? file, url: url)
    }

    static func open(_ app: Target) async throws -> NSRunningApplication {
        let options = NSWorkspace.OpenConfiguration()
        options.activates = true
        if let identifier = Bundle(url: app.url)?.bundleIdentifier,
           !NSRunningApplication.runningApplications(withBundleIdentifier: identifier).isEmpty {
            // Reopen the window even when the app process is already running.
            options.appleEvent = NSAppleEventDescriptor(
                eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEReopenApplication),
                targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID),
                transactionID: AETransactionID(kAnyTransactionID)
            )
        }
        let running = try await NSWorkspace.shared.openApplication(at: app.url, configuration: options)
        if running.isHidden { running.unhide() }
        if NSWorkspace.shared.frontmostApplication?.processIdentifier != running.processIdentifier {
            if NSRunningApplication.current.isActive {
                NSApp?.yieldActivation(to: running)
                running.activate(from: .current, options: [])
            } else {
                running.activate()
            }
        }
        for _ in 0..<20 {
            if hasForegroundWindow(running) || running.isTerminated { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        return running
    }

    static func hasForegroundWindow(_ app: NSRunningApplication) -> Bool {
        guard !app.isHidden, NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return false }
        return windows.contains { window in
            (window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == app.processIdentifier
                && (window[kCGWindowLayer as String] as? NSNumber)?.intValue == 0
        }
    }

    private static func normalized(_ name: String) -> String {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
    }

    private static func validated(_ name: String) -> String? {
        let input = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let allowed = CharacterSet.alphanumerics.union(.nonBaseCharacters).union(CharacterSet(charactersIn: " .&+'-()_,’"))
        guard !input.isEmpty, input.count <= 60, !input.contains(".."),
              input.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return nil }
        let name = input.lowercased().hasSuffix(".app") ? String(input.dropLast(4)) : input
        return name.isEmpty ? nil : name
    }
}

struct LauncherPanel: View {
    let requestLaunch: (AppLauncher.Target) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text("App Launcher").font(.title2.weight(.semibold))
            Text("Open an app installed on this Mac.").foregroundStyle(.secondary)
            HStack {
                TextField("App name", text: $name).textFieldStyle(.roundedBorder).onSubmit(choose)
                Button("Open", action: choose).buttonStyle(.borderedProminent)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if let error { Text(error).foregroundStyle(.red).font(.callout) }
            ForEach(AppLauncher.suggestedApps) { target in
                Button {
                    dismiss()
                    requestLaunch(target)
                } label: {
                    HStack {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: target.url.path))
                            .resizable().frame(width: 22, height: 22)
                        Text(target.name)
                        Spacer()
                        Image(systemName: "arrow.up.right").foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            HStack {
                Button("Browse Apps…", action: browse)
                Spacer()
                Button("Done") { dismiss() }
            }
        }
        .padding(24)
        .frame(width: 420)
    }

    private func choose() {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        guard let app = AppLauncher.find(name) else {
            error = "I couldn’t find \(name). Browse to its app bundle to open it."
            return
        }
        dismiss()
        requestLaunch(app)
    }

    private func browse() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.begin { result in
            guard result == .OK, let url = panel.url else { return }
            guard let app = AppLauncher.installedApp(at: url) else {
                error = "Choose a macOS app bundle."
                return
            }
            dismiss()
            requestLaunch(app)
        }
    }
}
