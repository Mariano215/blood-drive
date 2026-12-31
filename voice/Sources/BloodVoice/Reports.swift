import Foundation
import SwiftUI

/// What the background app wrote down. It has the names of buttons and menus, never what was typed or said.
struct Reports {
    struct Action: Identifiable { let id: Int; let when: String; let what: String; let result: String }
    struct Talk: Identifiable { let id: String; let when: String; let how: String; let cost: String }
    struct Day: Identifiable { let id: String; let what: String }
    var actions: [Action] = []
    var talks: [Talk] = []
    var days: [Day] = []
    var warning: String?

    /// What this version of the background app can do. An older one refuses a request that it does not know.
    static func features(_ socket: LineSocket) throws -> Set<String> {
        Set(try socket.ask(["id": 0, "op": "ping"])["features"] as? [String] ?? [])
    }

    static func load(from path: String = Settings.socket, usage: URL = Usage.file) throws -> Reports {
        let socket = try LineSocket(path: path)
        guard try features(socket).contains("reports") else { throw Problem("This version of the Blood Drive background app has no reports yet.") }
        var reports = Reports(), id = 0
        func ask(_ about: String, _ more: [String: Any] = [:]) throws -> [String: Any] {
            id += 1
            let reply = try socket.ask(["id": id, "op": "report", "about": about].merging(more) { a, _ in a })
            guard reply["ok"] as? Bool == true, let report = reply["report"] as? [String: Any] else {
                throw Problem("The report did not arrive: \((reply["error"] as? [String: Any])?["message"] ?? "no details")")
            }
            if let warning = report["warning"] as? String { reports.warning = warning }
            return report
        }
        let actions = try ask("actions", ["last": 100])["actions"] as? [[String: Any]] ?? []
        reports.actions = actions.reversed().enumerated().map { action($0.offset, $0.element) }
        for talk in talks(in: usage).prefix(10) {
            let receipt = try ask("session", ["session": talk.id])["receipt"] as? [String: Any] ?? [:]
            reports.talks.append(Talk(id: talk.id, when: talk.when, how: talk.how, cost: cost(receipt)))
        }
        let days = try ask("sent")["days"] as? [[String: Any]] ?? []
        reports.days = days.suffix(30).reversed().map(day)
        return reports
    }

    static func cost(_ receipt: [String: Any]) -> String {
        guard receipt["recorded"] as? Bool == true else { return "Not recorded" }
        if receipt["cost_nanodollars"] as? Int == 0, receipt["unknown_price"] as? Int == 0 { return "$0.00" }
        return receipt["cost"] as? String ?? "Unknown"
    }

    static func action(_ id: Int, _ a: [String: Any]) -> Action {
        let kind = a["action"] as? String ?? "action"
        let verb = ["press": "Press", "open": "Open", "close": "Close", "menu": "Choose", "choose": "Choose", "type": "Type text", "insert": "Type text", "list": "Look at the window", "marks": "Look for things to click", "visit": "Go to", "select": "Select", "hit": "Click", "keys": "Press keys"][kind] ?? kind.replacingOccurrences(of: "_", with: " ").capitalized
        let names = (a["names"] as? [String])?.joined(separator: ", ")
        let app = a["app"] as? String
        let what = ["open", "close"].contains(kind) ? [verb, app ?? "an app"] : [verb, names, app.map { "in \($0)" }].compactMap { $0 }
        let code = a["code"] as? String ?? ""
        let results = ["ok": "Done", "declined": "You said no", "not_found": "Not found", "stopped": "Stopped", "blocked_app": "This app is blocked",
                       "bad_settings": "The settings are damaged", "timeout": "Took too long", "not_open": "It was not open", "still_open": "Still open", "not_trusted": "macOS did not allow it"]
        var result = results[code] ?? code.replacingOccurrences(of: "_", with: " ").capitalized
        if code == "ok", [a["app_answer"], a["action_answer"]].contains(where: { $0 as? String == "yes" }) { result += ", you said yes" }
        return Action(id: id, when: time(a["at"] as? String), what: what.joined(separator: " "), result: result)
    }

    static func day(_ d: [String: Any]) -> Day {
        let name = d["day"] as? String ?? ""
        switch d["state"] as? String {
        case "none_reported": return Day(id: name, what: "Nothing reported")
        case "sent":
            let services = (d["services"] as? [[String: Any]] ?? []).map { service in
                let who = [service["provider"], service["model"]].compactMap { $0 as? String }.joined(separator: ", ")
                guard let seconds = service["connected_seconds"] as? Int else { return who }
                return "\(who): connected \(minutes(seconds)), also in silence"
            }
            return Day(id: name, what: services.isEmpty ? "Sent, no details" : services.joined(separator: "\n"))
        default: return Day(id: name, what: "Not recorded")
        }
    }

    static func minutes(_ seconds: Int) -> String { seconds < 60 ? "\(seconds) s" : "\(seconds / 60) min \(seconds % 60) s" }

    /// The newest talks first, from the voice's own records.
    static func talks(in file: URL) -> [(id: String, when: String, how: String)] {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        var seen = Set<String>(), talks: [(id: String, when: String, how: String)] = []
        for line in text.split(separator: "\n").reversed() {
            guard let json = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let id = json["session"] as? String, seen.insert(id).inserted else { continue }
            let how = ["local": "Voice on this Mac", "gemini": "Gemini voice", "text": "Text only"][json["mode"] as? String ?? ""] ?? "Unknown"
            talks.append((id, time(json["at"] as? String), how))
        }
        return talks
    }

    static func time(_ text: String?) -> String {
        guard let text else { return "" }
        let exact = ISO8601DateFormatter()
        exact.formatOptions.insert(.withFractionalSeconds)
        guard let date = exact.date(from: text) ?? ISO8601DateFormatter().date(from: text) else { return text }
        return date.formatted(date: .abbreviated, time: .shortened)
    }
}

struct ReportsPage: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            if let problem = model.reportProblem { Text(problem) }
            if let warning = model.reports?.warning { Text(warning).foregroundStyle(.red) }
            if let reports = model.reports {
                Section("What left this Mac") {
                    if let last = Updates.lastAnswer {
                        LabeledContent("Last update check") { Text("GitHub, \(last.formatted(date: .abbreviated, time: .shortened))") }
                    }
                    if reports.days.isEmpty { Text("Not recorded").foregroundStyle(.secondary) }
                    ForEach(reports.days) { day in LabeledContent(day.id) { Text(day.what).multilineTextAlignment(.trailing) } }
                }
                Section("What each talk cost") {
                    if reports.talks.isEmpty { Text("No talks recorded").foregroundStyle(.secondary) }
                    ForEach(reports.talks) { talk in
                        LabeledContent { Text(talk.cost) } label: { Text(talk.how); Text(talk.when) }
                    }
                }
                Section {
                    if reports.actions.isEmpty { Text("No actions recorded").foregroundStyle(.secondary) }
                    ForEach(reports.actions) { action in
                        LabeledContent { Text(action.result) } label: { Text(action.what); Text(action.when) }
                    }
                } header: { Text("What Blood Drive did") } footer: { caption("The text that it types is never recorded.") }
            }
        }
        .formStyle(.grouped)
        .frame(width: 460, height: 520)
        .task { await model.loadReports() }
    }
}
