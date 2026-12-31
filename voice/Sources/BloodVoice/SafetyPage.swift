import AppKit
import SwiftUI

/// The apps that Blood Drive may never touch, and the ones that the user allowed.
/// The background app keeps the rules. This only edits the list of blocked apps and shows the other one.
enum AppRules {
    static let key = "blocked_apps"

    /// Nil if the list is damaged. The background app then acts in no app.
    static func blocked(in url: URL = Settings.file) -> [String]? {
        guard let all = Settings.all(in: url) else { return nil }
        guard let value = all[key] else { return [] }
        return value as? [String]
    }

    static let unblockedKey = "unblocked_apps"

    /// Built-in blocked apps that the user allowed. A damaged list allows none, as in the background app.
    static func unblocked(in url: URL = Settings.file) -> [String] { Settings.all(in: url)?[unblockedKey] as? [String] ?? [] }

    static func setUnblocked(_ app: String, _ on: Bool, in url: URL = Settings.file) throws {
        let others = unblocked(in: url).filter { $0.lowercased() != app.lowercased() }
        try Settings.write(unblockedKey, on ? others + [app] : others, to: url)
    }

    struct BuiltIn: Equatable, Identifiable {
        let id: String, name: String
    }

    /// The apps on this Mac that are blocked from the start. The client has the list, so there is only one.
    static func builtIn(client: URL? = TaskRunner.findClient(), isHere: (String) -> Bool = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil }) -> [BuiltIn] {
        guard let client else { return [] }
        let process = Process(), output = Pipe()
        process.executableURL = client
        process.arguments = ["apps", "--json"]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return [] }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let all = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["never"] as? [[String: Any]] ?? []
        return all.compactMap { app in
            guard let id = app["id"] as? String, let name = app["name"] as? String, isHere(id) else { return nil }
            return BuiltIn(id: id, name: name)
        }
    }

    static let addedKey = "added_apps"

    /// An app that the user picked. That is their Yes, but never one for an AI assistant. `names` are other names that they say for it.
    struct Added: Equatable, Identifiable {
        let path: String, bundleID: String
        var names: [String] = []
        var id: String { path }
        var name: String { ((path as NSString).lastPathComponent as NSString).deletingPathExtension }
    }

    static func added(in url: URL = Settings.file) -> [Added] {
        (Settings.all(in: url)?[addedKey] as? [Any] ?? []).compactMap { item in
            guard let item = item as? [String: Any], let path = item["path"] as? String, path.hasPrefix("/"), path.hasSuffix(".app"), let id = item["bundle_id"] as? String else { return nil }
            return Added(path: path, bundleID: id, names: item["names"] as? [String] ?? [])
        }
    }

    static func setAdded(_ apps: [Added], in url: URL = Settings.file) throws {
        try Settings.write(addedKey, apps.map { ["path": $0.path, "bundle_id": $0.bundleID, "names": $0.names] }, to: url)
    }

    /// Why this app can't be added, or nil. `folders` has the paths of the installed apps.
    static func problem(adding app: Added, to added: [Added], blocked: [String], installed: [String]) -> String? {
        if app.bundleID.isEmpty { return "\(app.name) has no identifier, so Blood Drive can't remember it. It asks each time." }
        if app.bundleID.hasPrefix("io.github.mariano215.blood-drive") || app.bundleID.hasPrefix("local.blood-drive") { return "Blood Drive never acts in its own windows." }
        if blocked.contains(where: { $0.lowercased() == app.bundleID.lowercased() || $0 == app.path }) { return "\(app.name) is on your list of apps that Blood Drive may never touch. Remove it there first." }
        let same = { (path: String) in real(URL(fileURLWithPath: path)).path != app.path && (path as NSString).lastPathComponent.lowercased() == (app.path as NSString).lastPathComponent.lowercased() }
        if let other = (installed + added.map(\.path)).first(where: same) { return "There is another app with the name \(app.name), at \(other). Rename one of them first." }
        return nil
    }

    /// Why `name` can't be another name for this app, or nil. It must not take the name of another app.
    static func problem(name: String, for app: Added, added: [Added], installed: [String]) -> String? {
        let key = Apps.joined(name)
        if key.count < 2 { return "“\(name)” is too short for a name." }
        if let other = installed.first(where: { Apps.joined($0) == key && $0 != app.name }) { return "“\(name)” is the name of another app, \(other)." }
        if let other = added.first(where: { $0.path != app.path && ($0.names + [$0.name]).contains { Apps.joined($0) == key } }) { return "“\(name)” is already a name for \(other.name)." }
        return nil
    }

    static func setBlocked(_ apps: [String], in url: URL = Settings.file) throws { try Settings.write(key, apps, to: url) }

    /// The place without links in it.
    static func real(_ url: URL) -> URL {
        guard let found = realpath(url.path, nil) else { return url }
        defer { free(found) }
        return URL(fileURLWithPath: String(cString: found))
    }

    /// Its bundle identifier, or its full path if it has none.
    static func id(of app: URL) -> String { Bundle(url: app)?.bundleIdentifier ?? app.path }

    static func allowed(in folder: URL = Settings.supportFolder) -> [String] {
        // The second file has the apps for AI assistants. Remove takes an app out of both.
        let list = ["allowed-apps.json", "allowed-for-assistants.json"].flatMap { name in
            (try? Data(contentsOf: folder.appendingPathComponent(name))).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [[String: Any]] } ?? []
        }
        var seen = Set<String>()
        return list.compactMap { ($0["bundle_id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? $0["program"] as? String }.filter { seen.insert($0).inserted }
    }

    /// The name that people know, such as Notes for com.apple.Notes.
    static func name(_ id: String) -> String {
        let place = id.hasPrefix("/") ? URL(fileURLWithPath: id) : NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
        return place.map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") } ?? id
    }
}

struct SafetyPage: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section {
                Picker("Blood Drive may", selection: model.choice("actions") { $0.actions.rawValue }) {
                    Text("Only practice").tag("practice")
                    Text("Use my apps").tag("apps")
                }
                Picker("Ask me before", selection: model.choice("confirm") { $0.confirm.rawValue }) {
                    Text("Risky actions").tag("risky")
                    Text("Every action").tag("every")
                }
                LabeledContent("Stop listening") { ShortcutButton(model: model, name: "stop-shortcut") }
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    caption("Blood Drive asks before it uses an app for the first time, before risky actions, and each time it closes an app.")
                    caption("The shortcut works in every app while the microphone is on. It also stops the answer and any action.")
                }
            }
            Section("Apps that Blood Drive may never touch") {
                if let blocked = model.blocked {
                    ForEach(blocked, id: \.self) { app in
                        LabeledContent(AppRules.name(app)) { Button("Remove") { model.block(blocked.filter { $0 != app }) } }
                    }
                    Button("Block App…") { model.chooseBlocked() }
                } else {
                    Text("The list is damaged, so Blood Drive acts in no app. Repair or delete \(Settings.file.path).").foregroundStyle(.red)
                }
            }
            if !model.builtIn.isEmpty {
                Section {
                    ForEach(model.builtIn) { app in
                        let open = model.unblocked.contains { $0.lowercased() == app.id.lowercased() }
                        LabeledContent(app.name) {
                            Button(open ? "Block Again" : "Allow…") { model.setUnblocked(app, !open) }
                        }
                    }
                } header: { Text("Blocked from the start") } footer: {
                    caption("These hold passwords, money, settings or commands. AI assistants such as Claude and cloud models can never use them, also if you allow them here.")
                }
            }
            Section {
                LabeledContent(Everyday.summary(model.everyday)) { Button("Choose…") { model.chooseEveryday() } }
            } header: { Text("Everyday apps") } footer: {
                caption("Blood Drive uses these for you without the first question. AI assistants such as Claude and cloud models still ask for each app, and closing an app and risky actions ask every time.")
            }
            Section {
                ForEach(model.added) { app in AddedRow(model: model, app: app) }
                Button("Add App…") { model.chooseAdded() }
            } header: { Text("Apps that you added") } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    if !model.addNote.isEmpty { Text(model.addNote).foregroundStyle(.red) }
                    caption("Blood Drive uses these for you without the first question, from any folder. AI assistants such as Claude still ask. For “Also called”, type the names that you say, with commas between them.")
                }
            }
            if !model.allowed.isEmpty {
                Section("Apps that you allowed, also for AI assistants") {
                    ForEach(model.allowed, id: \.self) { app in
                        LabeledContent(AppRules.name(app)) { if model.canForget { Button("Remove") { model.forget(app) } } }
                    }
                 }
            }
            Section {
                Picker("Keep records", selection: model.choice("keep-records") { $0.keepRecords.rawValue }) {
                    Text("Off").tag("off")
                    Text("30 days").tag("30_days")
                    Text("Forever").tag("forever")
                }
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    if !model.note.isEmpty { Text(model.note).foregroundStyle(.red) }
                    caption("Records are actions, times and costs, never what you say or type. They stay on this Mac. Off also deletes the ones that are there.")
                    caption("Ollama, which runs the AI model on this Mac, can keep your conversations on the disk for about a day. This setting doesn't change that.")
                }
            }
        }
        .formStyle(.grouped)
        // It scrolls, because its lists can be longer than the screen of a MacBook.
        .frame(width: 460, height: 620)
    }
}

/// An app that the user added, with the other names for it. They are saved after Return, or when the field is left.
private struct AddedRow: View {
    @ObservedObject var model: SettingsModel
    let app: AppRules.Added
    @State private var names = ""
    @FocusState private var typing: Bool

    var body: some View {
        LabeledContent(app.name) { Button("Remove") { model.removeAdded(app) } }.help(app.path)
        TextField("Also called", text: $names, prompt: Text("Other names that you say"))
            .focused($typing)
            .onSubmit { save() }
            .onChange(of: typing) { if !typing { save() } }
            .onAppear { names = app.names.joined(separator: ", ") }
    }

    private func save() {
        let new = names.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if new != app.names { model.rename(app, new) }
    }
}

/// Shows the shortcut. After a click, the next keys become the new one, and Escape alone keeps the old one.
struct ShortcutButton: View {
    @ObservedObject var model: SettingsModel
    let name: String
    @State private var watch: Any?
    @State private var problem: String?

    var body: some View {
        let shown = name == "stop-shortcut" ? model.settings.stopShortcut : model.settings.talkShortcut
        VStack(alignment: .trailing) {
            Button(watch == nil ? shown?.symbols ?? "Off" : "Press the new keys…") { watch == nil ? listen() : done() }
                .help("Click, then press the new keys")
                .onDisappear { done() }
            if let problem { Text(problem).font(.callout).foregroundStyle(.red) }
        }
    }

    private func listen() {
        problem = nil
        tell(TalkKeyTaken.words[0])
        watch = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let flags = event.modifierFlags.intersection([.control, .option, .shift, .command])
            if let new = Shortcut(code: event.keyCode, flags: flags) {
                problem = new.problem(for: name, model.settings)
                if problem == nil { model.set(name, new.text) }
                done()
            } else if flags.isEmpty, event.keyCode == 53 { done() } else { NSSound.beep() }
            return nil
        }
    }

    private func done() {
        guard let watch else { return }
        NSEvent.removeMonitor(watch)
        self.watch = nil
        tell(TalkKeyTaken.words[1])
    }

    /// The app holds its shortcuts back meanwhile, or the old one would start a talk and never get here.
    private func tell(_ words: String) {
        if ProcessInfo.processInfo.environment[Updates.asks] != nil { print(words) }
    }
}

func caption(_ text: String) -> some View {
    Text(text).font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
}
