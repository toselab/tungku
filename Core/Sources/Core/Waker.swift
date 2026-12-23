import Foundation

// note: a sleeping site's requests are handed here by the web server. The listener
// reads the head of the request, asks for the site named in Host to be started and answers 307
// to the same address, so the caller sends the request again, method and body kept, and then
// reaches the started site. It listens on this Mac only, on a port the system picks.
public final class Waker: @unchecked Sendable {
  public let port: Int
  private let source: any DispatchSourceRead

  public init(wake: @escaping @Sendable (_ host: String) async -> Bool) throws {
    let descriptor = Darwin.socket(AF_INET, SOCK_STREAM, 0)
    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    var size = socklen_t(MemoryLayout<sockaddr_in>.size)
    let bound = withUnsafePointer(to: &address) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(descriptor, $0, size) }
    }
    let named = withUnsafeMutablePointer(to: &address) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(descriptor, $0, &size) }
    }
    guard descriptor >= 0, bound == 0, named == 0, listen(descriptor, 64) == 0 else {
      close(descriptor)
      throw CocoaError(.fileWriteUnknown)
    }
    port = Int(UInt16(bigEndian: address.sin_port))
    source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: .global())
    source.setEventHandler {
      let caller = accept(descriptor, nil, nil)
      guard caller >= 0 else { return }
      var (on, wait) = (Int32(1), timeval(tv_sec: 5, tv_usec: 0))
      setsockopt(caller, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
      setsockopt(caller, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
      Task.detached {
        var asked = Data()
        var buffer = [UInt8](repeating: 0, count: 16384)
        while asked.range(of: Data("\r\n\r\n".utf8)) == nil, asked.count < 65536 {
          let count = read(caller, &buffer, buffer.count)
          guard count > 0 else { break }
          asked.append(buffer, count: count)
        }
        let reply = await Self.answer(to: String(decoding: asked, as: UTF8.self), wake: wake)
        _ = Data(reply.utf8).withUnsafeBytes { write(caller, $0.baseAddress, $0.count) }
        close(caller)
      }
    }
    source.setCancelHandler { close(descriptor) }
    source.resume()
  }

  public func stop() { source.cancel() }

  static func answer(to request: String, wake: (String) async -> Bool) async -> String {
    let lines = request.split(separator: "\r\n", omittingEmptySubsequences: false)
    let first = lines.first?.split(separator: " ") ?? []
    let header = { (name: String) in
      lines.dropFirst().first { $0.lowercased().hasPrefix("\(name):") }
        .map { $0.dropFirst(name.count + 1).trimmingCharacters(in: .whitespaces) }
    }
    let end = "Content-Length: 0\r\nConnection: close\r\n\r\n"
    let failed = localized("This site could not be started.") + "\n"
    guard first.count == 3, first[1].hasPrefix("/"),
      first[1].unicodeScalars.allSatisfy({ $0.value > 32 && $0.value != 127 }),
      let host = header("host"),
      host.wholeMatch(of: /[A-Za-z0-9.-]+(:[0-9]+)?/) != nil,
      await wake(String(host.split(separator: ":")[0]).lowercased())
    else {
      return "HTTP/1.1 503 Service Unavailable\r\nRetry-After: 5\r\n"
        + "Content-Type: text/plain; charset=utf-8\r\nContent-Length: \(failed.utf8.count)\r\n"
        + "Connection: close\r\n\r\n\(failed)"
    }
    let scheme = header("x-forwarded-proto") == "http" ? "http" : "https"
    return "HTTP/1.1 307 Temporary Redirect\r\nLocation: \(scheme)://\(host)\(first[1])\r\n\(end)"
  }
}
