import Foundation

public struct ControlRequest: Codable, Sendable {
  public var arguments: [String]
  public var folder: String
  public var isAgent: Bool
  public var call: String?
  public var cancels: Bool?

  public init(
    arguments: [String], folder: String, isAgent: Bool = false, call: String? = nil,
    cancels: Bool? = nil
  ) {
    self.arguments = arguments
    self.folder = folder
    self.isAgent = isAgent
    (self.call, self.cancels) = (call, cancels)
  }
}

public struct ControlReply: Codable, Sendable {
  public var status: Int32
  public var text: String
  public var run: [String]?
  public var json: String?
  public var note: String?

  public init(
    status: Int32 = 0, text: String, run: [String]? = nil, json: String? = nil, note: String? = nil
  ) {
    self.status = status
    self.text = text
    self.run = run
    self.json = json
    self.note = note
  }
}

extension Unicode.Scalar {
  fileprivate var isControl: Bool {
    switch properties.generalCategory {
    case .control, .lineSeparator, .paragraphSeparator: true
    default: properties.isBidiControl
    }
  }
}

// note: what comes from outside the app (a mail, a log, a branch's name, what a program says) can
// hold characters that command a terminal, end a line or turn the reading order. An answer shows
// each as a replacement character, and a field of a row stays on one line; JSON escapes them.
extension String {
  public var harmless: String { mapped { $0 == "\n" || $0 == "\t" ? $0 : "\u{FFFD}" } }

  public var harmlessInColor: String {
    let colors = ranges(of: /\u{1B}\[[0-9;]*m/.matchingSemantics(.unicodeScalar))
    var (text, rest) = ("", startIndex)
    for color in colors {
      text += String(self[rest..<color.lowerBound]).harmless + self[color]
      rest = color.upperBound
    }
    return text + String(self[rest...]).harmless + (colors.isEmpty ? "" : "\u{1B}[0m")
  }

  public var onOneLine: String { mapped { $0.properties.isWhitespace ? " " : "\u{FFFD}" } }

  public var withControlsEscaped: String {
    var text = UnicodeScalarView()
    for scalar in unicodeScalars {
      if scalar.isControl, scalar != "\n" {
        text.append(contentsOf: String(format: "\\u%04x", scalar.value).unicodeScalars)
      } else {
        text.append(scalar)
      }
    }
    return String(text)
  }

  private func mapped(_ shown: (Unicode.Scalar) -> Unicode.Scalar) -> String {
    guard unicodeScalars.contains(where: \.isControl) else { return self }
    var text = UnicodeScalarView()
    for scalar in replacing("\r\n", with: "\n").unicodeScalars {
      text.append(scalar.isControl ? shown(scalar) : scalar)
    }
    return String(text)
  }

  public var isLikeAnOption: Bool { contains(/^--?[A-Za-z]/) }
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
    _ arguments: [String], folder: String, socket: URL, appName: String, call: String? = nil
  ) -> ControlReply {
    let request = ControlRequest(arguments: arguments, folder: folder, isAgent: true, call: call)
    guard let reply = send(request, to: socket) else {
      return ControlReply(status: 69, text: "\(appName) is not running. Open it, then try again.")
    }
    return reply
  }

  public static func cancel(_ call: String, socket: URL) {
    _ = send(
      ControlRequest(arguments: [], folder: "/", isAgent: true, call: call, cancels: true),
      to: socket)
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
