// Makes one call to Anthropic for `blood-drive ask`, with the system's networking, and ends.
// The key stays in this process. Nothing else of Blood Drive reads it.
//
// Standard input: the size of the request in bytes, a new line, and the request as JSON. It then stays
// open. When it closes, the caller stopped or is gone, and this ends the call.
// Standard output: one word and a new line, then a text. The word is the HTTP status, or no_key,
// no_access, offline (nothing was sent), lost, timeout or too_long.
//
// For tests, BLOOD_DRIVE_ANTHROPIC_PORT names a stand-in server on this Mac. Then this never reads the
// Keychain. The key is BLOOD_DRIVE_ANTHROPIC_KEY and the time limit BLOOD_DRIVE_ANTHROPIC_SECONDS.
import Foundation
import Security

let service = "blood-drive-anthropic"
let longest = 4 << 20
let env = ProcessInfo.processInfo.environment
let test = env["BLOOD_DRIVE_ANTHROPIC_PORT"].map { UInt16($0) ?? 0 }
let seconds = test == nil ? 60 : Double(env["BLOOD_DRIVE_ANTHROPIC_SECONDS"] ?? "") ?? 60

func end(_ word: String, _ text: Data = Data()) -> Never {
    FileHandle.standardOutput.write(Data("\(word)\n".utf8) + text)
    exit(0)
}

func readKey() -> String {
    var data = Data((env["BLOOD_DRIVE_ANTHROPIC_KEY"] ?? "").utf8)
    if test == nil {
        var item: CFTypeRef?
        let status = SecItemCopyMatching([
            kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecReturnData: true,
        ] as CFDictionary, &item)
        if status == errSecItemNotFound { end("no_key") }
        guard status == errSecSuccess, let found = item as? Data else { end("no_access") }
        data = found
    }
    let key = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    // Anything else can't be in a header.
    guard !key.isEmpty, key.utf8.allSatisfy({ $0 > 32 && $0 < 127 }) else { end("no_key") }
    return key
}

/// Anthropic does not redirect. If someone else does, the key and the text must not follow.
final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

guard let size = readLine().flatMap({ Int($0) }), size > 0, size <= longest else { exit(2) }
var body = Data(count: size)
guard body.withUnsafeMutableBytes({ fread($0.baseAddress, 1, size, stdin) }) == size else { exit(2) }
Thread.detachNewThread {
    while getchar() != EOF {}
    // Not `exit`, which can wait for the call.
    _exit(3)
}

let key = readKey()
var request = URLRequest(url: URL(string: test.map { "http://127.0.0.1:\($0)/v1/messages" } ?? "https://api.anthropic.com/v1/messages")!)
request.httpMethod = "POST"
request.httpBody = body
request.setValue(key, forHTTPHeaderField: "x-api-key")
request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
request.setValue("application/json", forHTTPHeaderField: "content-type")
let settings = URLSessionConfiguration.ephemeral
settings.urlCache = nil
settings.timeoutIntervalForRequest = seconds
settings.timeoutIntervalForResource = seconds
URLSession(configuration: settings, delegate: NoRedirect(), delegateQueue: nil).dataTask(with: request) { data, response, error in
    if let error {
        let code = (error as? URLError)?.code
        if code == .timedOut { end("timeout") }
        let unsent: [URLError.Code] = [.notConnectedToInternet, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .secureConnectionFailed]
        end(code.map(unsent.contains) == true ? "offline" : "lost", Data(error.localizedDescription.replacingOccurrences(of: key, with: "(key)").utf8))
    }
    let data = data ?? Data()
    if data.count > longest { end("too_long") }
    let text = String(decoding: data, as: UTF8.self).replacingOccurrences(of: key, with: "(key)")
    end("\((response as? HTTPURLResponse)?.statusCode ?? 0)", Data(text.utf8))
}.resume()
dispatchMain()
