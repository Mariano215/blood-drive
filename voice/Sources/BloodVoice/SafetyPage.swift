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

    static func setBlocked(_ apps: [String], in url: URL = Settings.file) throws { try Settings.write(key, apps, to: url) }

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
                    Text("Use Calculator").tag("calculator")
                }
                Picker("Ask me before", selection: model.choice("confirm") { $0.confirm.rawValue }) {
                    Text("Risky actions").tag("risky")
                    Text("Every action").tag("every")
                }
                LabeledContent("Stop listening") { ShortcutButton(model: model) }
            } footer: {
                caption("The shortcut works in every app while the microphone is on. It also stops the answer and any action.")
            }
            Section("Apps that Blood Drive may never touch") {
                if let blocked = model.blocked {
                    ForEach(blocked, id: \.self) { app in
                        LabeledContent(AppRules.name(app)) { Button("Remove") { model.block(blocked.filter { $0 != app }) } }
                    }
                    Button("Add App…") { model.chooseBlocked() }
                } else {
                    Text("The list is damaged, so Blood Drive acts in no app. Repair or delete \(Settings.file.path).").foregroundStyle(.red)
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
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Shows the shortcut. After a click, the next keys become the new one, and Escape alone keeps the old one.
private struct ShortcutButton: View {
    @ObservedObject var model: SettingsModel
    @State private var watch: Any?

    var body: some View {
        Button(watch == nil ? model.settings.stopShortcut.symbols : "Press the new keys…") { watch == nil ? listen() : done() }
            .help("Click, then press the new keys")
            .onDisappear { done() }
    }

    private func listen() {
        watch = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let flags = event.modifierFlags.intersection([.control, .option, .shift, .command])
            if let new = Shortcut(code: event.keyCode, flags: flags) {
                model.set("stop-shortcut", new.text)
                done()
            } else if flags.isEmpty, event.keyCode == 53 { done() } else { NSSound.beep() }
            return nil
        }
    }

    private func done() {
        if let watch { NSEvent.removeMonitor(watch) }
        watch = nil
    }
}

func caption(_ text: String) -> some View {
    Text(text).font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
}
