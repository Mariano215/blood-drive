import AudioCommon
import Foundation

/// Speech models from Hugging Face. The library asks there for a list of files at each start, and without the internet
/// it tries for almost two minutes for each model. So once a model is complete, it is loaded without that.
enum Saved {
    /// A port on this Mac where nobody listens, so the library uses the saved files at once. Not all of its loaders
    /// can do without the internet, but all of them read this variable.
    private static let nowhere = "http://127.0.0.1:9"
    private static let variable = "HF_ENDPOINT"
    private static let usual = ProcessInfo.processInfo.environment[variable]

    /// `load` gets how to download, and if it must use only the files that are here.
    static func load<T>(_ model: String, _ load: (DownloadOptions, _ offline: Bool) async throws -> T) async throws -> T {
        // Next to the files, so that it goes when they go.
        let mark = try HuggingFaceDownloader.getCacheDirectory(for: model).appendingPathComponent(".blood-drive-complete")
        func saved() async throws -> T {
            _ = usual
            setenv(variable, nowhere, 1)
            defer { if let usual { setenv(variable, usual, 1) } else { unsetenv(variable) } }
            return try await load(DownloadOptions(retryDelaysSeconds: []), true)
        }
        func online(_ delays: [Int]?) async throws -> T {
            let gaveUp = Flag()
            let result = try await load(DownloadOptions(retryDelaysSeconds: delays) { if $0.retryInSeconds == nil { gaveUp.set() } }, false)
            // Without the internet the library can also take files that are not all.
            if !gaveUp.isSet { FileManager.default.createFile(atPath: mark.path, contents: nil) }
            return result
        }
        if FileManager.default.fileExists(atPath: mark.path) {
            do { return try await saved() } catch {
                try Task.checkCancellation()
                log("The saved files of \(model) don't work, so it asks Hugging Face for them: \(error)")
            }
        }
        do { return try await online([]) } catch {
            try Task.checkCancellation()
            // The library calls the files of some voices incomplete, because it also looks for files that Hugging Face doesn't have.
            if let result = try? await saved() { return result }
            try Task.checkCancellation()
            // Only a real download is worth the waits between tries.
            return try await online(nil)
        }
    }

    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var on = false
        var isSet: Bool { lock.withLock { on } }
        func set() { lock.withLock { on = true } }
    }
}
