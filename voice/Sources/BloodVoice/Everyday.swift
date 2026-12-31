import AppKit

/// One question for the apps that people use every day, so that Blood Drive does not ask for each of them at its first use.
/// The answer counts for the person's own requests only. Assistants and cloud models keep their own question for each app,
/// and the background app never takes an app of its built-in blocked list from here. See docs/safety.md.
@MainActor
enum Everyday {
    nonisolated static let key = "everyday_apps", askedKey = "everyday_asked"

    struct App: Equatable { let path: String, bundleID: String, open: Bool
        var name: String { ((path as NSString).lastPathComponent as NSString).deletingPathExtension }
    }

    /// They show mostly what the person wrote or saved. They are marked from the start.
    nonisolated static let plain = """
        com.apple.calculator com.apple.iCal com.apple.clock com.apple.AddressBook com.apple.Dictionary com.apple.finder com.apple.freeform com.apple.iBooksX \
        com.apple.Maps com.apple.Music com.apple.Notes com.apple.Photos com.apple.podcasts com.apple.Preview com.apple.reminders com.apple.stocks \
        com.apple.TextEdit com.apple.TV com.apple.VoiceMemos com.apple.weather com.apple.Stickies com.apple.Keynote com.apple.Numbers com.apple.Pages com.apple.iWork.Keynote com.apple.iWork.Numbers com.apple.iWork.Pages \
        com.microsoft.Word com.microsoft.Excel com.microsoft.Powerpoint com.spotify.client
        """.split(separator: " ").map(String.init)
    /// They show what other people wrote, or any web page, also the one of a bank. A text there can mislead the AI model, so the person must mark them.
    nonisolated static let others = """
        com.apple.Safari com.google.Chrome org.mozilla.firefox com.microsoft.edgemac com.brave.Browser company.thebrowser.Browser com.apple.mail com.apple.MobileSMS \
        com.apple.FaceTime com.microsoft.Outlook com.microsoft.teams2 com.tinyspeck.slackmacgap net.whatsapp.WhatsApp us.zoom.xos notion.id
        """.split(separator: " ").map(String.init)

    /// The ones that are on this Mac, by name. Only from the folders for apps, so an app in Downloads never counts. `blocked` has the user's own
    /// blocked apps. Nil, if that list is damaged, gives none.
    nonisolated static func known(_ paths: [String]? = nil, blocked: [String]? = AppRules.blocked(), id: (String) -> String? = { Bundle(path: $0)?.bundleIdentifier }) -> [App] {
        guard let blocked else { return [] }
        let small = Set(blocked.map { $0.lowercased() })
        var found: [App] = []
        for path in paths ?? Apps.paths() + ["/System/Library/CoreServices/Finder.app"] {
            // The place without links, as macOS names it for a running app. Safari in /Applications is a link.
            let real = AppRules.real(URL(fileURLWithPath: path)).path
            guard real.hasSuffix(".app"), let id = id(real), plain.contains(id) || others.contains(id),
                  !small.contains(where: { $0 == id.lowercased() || $0 == real.lowercased() }), !found.contains(where: { $0.path == real }) else { continue }
            found.append(App(path: real, bundleID: id, open: others.contains(id)))
        }
        return found.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    nonisolated static func saved(in url: URL = Settings.file) -> [App] {
        (Settings.all(in: url)?[key] as? [Any] ?? []).compactMap { item in
            guard let item = item as? [String: Any], let path = item["path"] as? String, let id = item["bundle_id"] as? String else { return nil }
            return App(path: path, bundleID: id, open: others.contains(id))
        }
    }

    nonisolated static func save(_ apps: [App], in url: URL = Settings.file) throws {
        try Settings.write(key, apps.map { ["path": $0.path, "bundle_id": $0.bundleID] }, to: url)
        try Settings.write(askedKey, true, to: url)
    }

    /// If the person said Yes to it before, in any way, for their own requests.
    nonisolated static func isAllowed(_ app: App, in folder: URL = Settings.supportFolder) -> Bool {
        let file = folder.appendingPathComponent("settings.json")
        if saved(in: file).contains(where: { $0.path == app.path && $0.bundleID == app.bundleID }) || AppRules.added(in: file).contains(where: { $0.path == app.path && $0.bundleID == app.bundleID }) { return true }
        let single = (try? Data(contentsOf: folder.appendingPathComponent("allowed-apps.json"))).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [[String: Any]] } ?? []
        return single.contains { $0["bundle_id"] as? String == app.bundleID && ($0["program"] as? String)?.hasPrefix(app.path + "/") == true }
    }

    nonisolated static func summary(_ apps: [App]) -> String {
        switch apps.count {
        case 0: "Blood Drive asks for each app"
        case 1: "\(apps[0].name) is allowed"
        default: "\(apps.count) apps are allowed together"
        }
    }

    /// The window is open now.
    private(set) static var asks = false

    /// Asks once. People who allowed some apps before see only the rest, and what they allowed stays.
    static func offer() {
        guard !asks, !Settings.isOn(askedKey), Settings.all() != nil else { return }
        let rest = known().filter { !isAllowed($0) }
        asks = true
        defer { asks = false }
        do {
            let chosen = rest.isEmpty ? [] : EverydayWindow.ask(rest, marked: Set(rest.filter { !$0.open }.map(\.path)), first: true) ?? []
            try save(saved() + chosen)
        } catch { log("The answer could not be saved, so you will be asked again: \(error)") }
    }
}

/// The window with the list. Nothing in it is the button for Return, so that a key meant for another app allows nothing.
@MainActor
enum EverydayWindow {
    static let title = "Which apps may Blood Drive use for you?"
    static let first = "Without this, Blood Drive asks at the first use of each app. You can change it at any time in Settings, Safety and Privacy."
    static let limits = "Blood Drive still asks before it closes an app and before risky actions, such as sending or deleting. AI assistants such as Claude ask for each app."
    static let open = "These show messages or web pages from others, also your bank's. Mark them only if you want that."

    /// The marked apps, or nil if the person wants a question for each app, or changes nothing.
    static func ask(_ apps: [Everyday.App], marked: Set<String>, first: Bool) -> [Everyday.App]? {
        let (alert, boxes) = make(apps, marked: marked, first: first)
        NSApplication.shared.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return zip(apps, boxes).filter { $1.state == .on }.map(\.0)
    }

    static func make(_ apps: [Everyday.App], marked: Set<String>, first: Bool) -> (NSAlert, [NSButton]) {
        let boxes = apps.map { app in
            let box = NSButton(checkboxWithTitle: app.name, target: nil, action: nil)
            box.state = marked.contains(app.path) ? .on : .off
            box.toolTip = app.path
            return box
        }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = first ? "\(Self.first)\n\n\(limits)" : limits
        alert.accessoryView = list(zip(apps, boxes).map { ($0, $1) })
        alert.addButton(withTitle: first ? "Allow the Marked Apps" : "Save").keyEquivalent = ""
        alert.addButton(withTitle: first ? "Ask for Each App" : "Cancel").keyEquivalent = "\u{1b}"
        return (alert, boxes)
    }

    private static func list(_ rows: [(Everyday.App, NSButton)]) -> NSView {
        // Both lists have the same columns.
        let wide = rows.map { $0.1.fittingSize.width }.max() ?? 0
        func columns(_ boxes: [NSButton]) -> NSView {
            let half = (boxes.count + 1) / 2
            let grid = NSGridView(views: (0..<half).map { [boxes[$0], half + $0 < boxes.count ? boxes[half + $0] : NSGridCell.emptyContentView] })
            grid.columnSpacing = 24
            grid.rowSpacing = 6
            for i in 0..<2 { grid.column(at: i).width = wide }
            return grid
        }
        let plain = rows.filter { !$0.0.open }.map(\.1), others = rows.filter { $0.0.open }.map(\.1)
        var views = plain.isEmpty ? [] : [columns(plain)]
        if !others.isEmpty {
            let text = NSTextField(wrappingLabelWithString: open)
            text.preferredMaxLayoutWidth = 340
            text.textColor = .secondaryLabelColor
            views += [text, columns(others)]
        }
        let all = NSStackView(views: views)
        all.orientation = .vertical
        all.alignment = .leading
        all.spacing = 12
        // The alert places its extra view by the frame, and a stack view alone does not follow that.
        let size = all.fittingSize, place = NSView(frame: NSRect(x: 0, y: 0, width: max(340, size.width), height: size.height))
        place.addSubview(all)
        NSLayoutConstraint.activate([all.leadingAnchor.constraint(equalTo: place.leadingAnchor), all.topAnchor.constraint(equalTo: place.topAnchor)])
        return place
    }
}
