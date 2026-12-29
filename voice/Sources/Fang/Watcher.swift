import Foundation

/// Hears from the background app where each action happens, right before it does. It gets only rectangles.
/// Without that app, or with an older one, Fang just stays calm.
enum Watcher {
    static func start(_ path: String, _ act: @escaping (CGRect) -> Void) {
        Thread.detachNewThread {
            while follow(path, act) { sleep(1) }
        }
    }

    /// Returns when the connection ends. False if the app does not know this request.
    private static func follow(_ path: String, _ act: @escaping (CGRect) -> Void) -> Bool {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return true }
        defer { close(fd) }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        guard path.utf8.count < MemoryLayout.size(ofValue: address.sun_path) else { return false }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: Array(path.utf8)) }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        let request = Array(#"{"id":1,"op":"watch"}"#.utf8) + [10]
        guard result == 0, write(fd, request, request.count) == request.count else { return true }
        var buffer = Data(), chunk = [UInt8](repeating: 0, count: 4096)
        while true {
            let n = read(fd, &chunk, chunk.count)
            guard n > 0 else { return true }
            buffer.append(contentsOf: chunk[0..<n])
            while let end = buffer.firstIndex(of: 10) {
                let line = buffer[buffer.startIndex..<end]
                buffer = Data(buffer[(end + 1)...])
                guard let reply = try? JSONDecoder().decode(Reply.self, from: line), reply.ok else { return false }
                if let p = reply.place { DispatchQueue.main.async { act(CGRect(x: p.x, y: p.y, width: p.width, height: p.height)) } }
            }
        }
    }

    private struct Reply: Decodable { let ok: Bool, place: Place? }
    private struct Place: Decodable { let x, y, width, height: Double }
}
