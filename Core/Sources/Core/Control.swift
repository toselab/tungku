import Foundation

public struct ControlRequest: Codable, Sendable {
  public var arguments: [String]
  public var folder: String
  public var isAgent: Bool

  public init(arguments: [String], folder: String, isAgent: Bool = false) {
    self.arguments = arguments
    self.folder = folder
    self.isAgent = isAgent
  }
}

public struct ControlReply: Codable, Sendable {
  public var status: Int32
  public var text: String
  public var run: [String]?

  public init(status: Int32 = 0, text: String, run: [String]? = nil) {
    self.status = status
    self.text = text
    self.run = run
  }
}

// note: the running app answers its own command on a socket file in its data folder, which
// only this Mac's user can reach; a data folder with a path too long for a socket (104
// bytes) gets no answer, and the command then says the app is not running.
public enum Control {
  public static func socket(in locations: Locations) -> URL {
    locations.root.appending(path: "run/control.sock")
  }

  static func address(of socket: URL) -> sockaddr_un? {
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    let path = Array(socket.path.utf8)
    guard path.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
    withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path) }
    return address
  }

  public static func send(_ request: ControlRequest, to socket: URL) -> ControlReply? {
    let descriptor = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
    guard descriptor >= 0 else { return nil }
    defer { close(descriptor) }
    guard var address = address(of: socket) else { return nil }
    let size = socklen_t(MemoryLayout<sockaddr_un>.size)
    let connected = withUnsafePointer(to: &address) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(descriptor, $0, size) }
    }
    guard connected == 0, var message = try? JSONEncoder().encode(request) else { return nil }
    message.append(10)
    var on = Int32(1)
    setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    _ = message.withUnsafeBytes { write(descriptor, $0.baseAddress, $0.count) }
    var reply = Data()
    var buffer = [UInt8](repeating: 0, count: 65536)
    while true {
      let count = read(descriptor, &buffer, buffer.count)
      guard count > 0 else { break }
      reply.append(buffer, count: count)
    }
    return try? JSONDecoder().decode(ControlReply.self, from: reply)
  }

  public static func ask(
    _ arguments: [String], folder: String, socket: URL, appName: String
  ) -> ControlReply {
    let request = ControlRequest(arguments: arguments, folder: folder, isAgent: true)
    guard var reply = send(request, to: socket) else {
      return ControlReply(status: 69, text: "\(appName) is not running. Open it, then try again.")
    }
    if let run = reply.run, let program = run.first {
      reply.text = (try? Tool.run(program, Array(run.dropFirst()))) ?? "Nothing to show."
    }
    return reply
  }
}

public final class ControlServer: @unchecked Sendable {
  private let source: any DispatchSourceRead

  public init(
    socket: URL, answer: @escaping @Sendable (ControlRequest) async -> ControlReply
  ) throws {
    try? FileManager.default.removeItem(at: socket)
    try FileManager.default.createDirectory(
      at: socket.deletingLastPathComponent(), withIntermediateDirectories: true)
    let descriptor = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
    guard descriptor >= 0, var address = Control.address(of: socket) else {
      throw CocoaError(.fileWriteInvalidFileName)
    }
    let size = socklen_t(MemoryLayout<sockaddr_un>.size)
    let bound = withUnsafePointer(to: &address) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(descriptor, $0, size) }
    }
    guard bound == 0, listen(descriptor, 8) == 0 else {
      close(descriptor)
      throw CocoaError(.fileWriteUnknown)
    }
    source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: .global())
    source.setEventHandler {
      let caller = accept(descriptor, nil, nil)
      guard caller >= 0 else { return }
      var (on, wait) = (Int32(1), timeval(tv_sec: 2, tv_usec: 0))
      setsockopt(caller, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
      setsockopt(caller, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
      Task.detached {
        var asked = Data()
        var buffer = [UInt8](repeating: 0, count: 65536)
        while !asked.contains(10), asked.count < 1_000_000 {
          let count = read(caller, &buffer, buffer.count)
          guard count > 0 else { break }
          asked.append(buffer, count: count)
        }
        var reply = ControlReply(
          status: 64,
          text: asked.count < 1_000_000
            ? "The request could not be read." : "The request is over 1 MB.")
        if let end = asked.firstIndex(of: 10),
          let request = try? JSONDecoder().decode(ControlRequest.self, from: asked[..<end])
        {
          reply = await answer(request)
        }
        let said = (try? JSONEncoder().encode(reply)) ?? Data()
        _ = said.withUnsafeBytes { write(caller, $0.baseAddress, $0.count) }
        close(caller)
      }
    }
    source.setCancelHandler { close(descriptor) }
    source.resume()
  }

  public func stop() { source.cancel() }
}
