import Foundation
import Testing

@testable import Core

@Suite struct ControlTests {
  @Test func theAppAnswersItsCommandOnASocketFile() async throws {
    let folder = FileManager.default.temporaryDirectory
      .appending(path: "ct \(UUID().uuidString.prefix(8))")
    defer { try? FileManager.default.removeItem(at: folder) }
    let socket = folder.appending(path: "run/control.sock")
    let request = ControlRequest(arguments: ["start", "mysql-8.4"], folder: "/a b")
    #expect(Control.send(request, to: socket) == nil)
    let server = try ControlServer(socket: socket) { asked in
      ControlReply(
        status: asked.isAgent ? 77 : 0,
        text: (asked.arguments + [asked.folder]).joined(separator: "|"))
    }
    var reply: ControlReply?
    for _ in 0..<50 where reply == nil {
      reply = await Task.detached { Control.send(request, to: socket) }.value
      if reply == nil { try await Task.sleep(for: .milliseconds(50)) }
    }
    #expect(reply?.text == "start|mysql-8.4|/a b" && reply?.status == 0)
    let asAgent = await Task.detached {
      Control.ask(["status"], folder: "/", socket: socket, appName: "App")
    }.value
    #expect(asAgent.status == 77)
    let large = ControlRequest(arguments: [String(repeating: "x", count: 3_000_000)], folder: "/")
    let refused = await Task.detached { Control.send(large, to: socket) }.value
    #expect(refused?.status == 64 && refused?.text == "The request is over 1 MB.")
    server.stop()
    let gone = Control.ask(["status"], folder: "/", socket: folder, appName: "App")
    #expect(gone.status == 69 && gone.text.contains("App is not running"))
  }

  func answer(_ message: String, call: ([String]) -> ControlReply = { _ in ControlReply(text: "") })
    throws -> [String: Any]?
  {
    try MCP.answer(to: Data(message.utf8), name: "app", version: "1.0", call: call)
      .map { try #require(try JSONSerialization.jsonObject(with: $0) as? [String: Any]) }
  }

  @Test func theAgentProtocolListsAndCallsTools() throws {
    let start = try #require(
      try answer(
        #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26"}}"#
      ))
    let result = try #require(start["result"] as? [String: Any])
    #expect(result["protocolVersion"] as? String == "2025-03-26")
    #expect((result["serverInfo"] as? [String: String])?["name"] == "app")
    #expect(start["jsonrpc"] as? String == "2.0" && start["id"] as? Int == 1)
    #expect(result["instructions"] == nil)
    let told = try #require(
      MCP.answer(
        to: Data(#"{"jsonrpc":"2.0","id":2,"method":"initialize"}"#.utf8), name: "app",
        version: "1.0", instructions: "Rules"
      ) { _ in ControlReply(text: "") })
    let first = try #require(try JSONSerialization.jsonObject(with: told) as? [String: Any])
    #expect((first["result"] as? [String: Any])?["instructions"] as? String == "Rules")
    #expect(try answer(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#) == nil)

    let list = try #require(try answer(#"{"jsonrpc":"2.0","id":"a","method":"tools/list"}"#))
    let tools = try #require((list["result"] as? [String: Any])?["tools"] as? [[String: Any]])
    #expect(tools.count == MCP.tools.count && tools.allSatisfy { $0["inputSchema"] != nil })
    #expect(!tools.contains { ($0["name"] as? String)?.contains("remove") == true })

    var asked: [String] = []
    let call = try #require(
      try answer(
        #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"database_create","#
          + #""arguments":{"name":"shop","server":"mysql-8.4"}}}"#
      ) {
        asked = $0
        return ControlReply(status: 1, text: "MySQL 8.4 is not running.")
      })
    #expect(asked == ["db", "create", "shop", "mysql-8.4"])
    let content = try #require((call["result"] as? [String: Any])?["content"] as? [[String: Any]])
    #expect(content.first?["text"] as? String == "MySQL 8.4 is not running.")
    #expect((call["result"] as? [String: Any])?["isError"] as? Bool == true)
    _ = try answer(
      #"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"site_new","#
        + #""arguments":{"framework":"static","name":"shop","web_server":"Nginx","#
        + #""database":"none"}}}"#
    ) {
      asked = $0
      return ControlReply(text: "https://shop.local")
    }
    #expect(asked == ["site", "new", "static", "shop", "--nginx", "--database", "none"])
    _ = try answer(
      #"{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"site_new","#
        + #""arguments":{"framework":"laravel-go","name":"shop"}}}"#
    ) {
      asked = $0
      return ControlReply(text: "https://shop.local")
    }
    #expect(asked == ["site", "new", "laravel-go", "shop"])

    let unknown = try #require(try answer(#"{"jsonrpc":"2.0","id":3,"method":"resources/list"}"#))
    #expect((unknown["error"] as? [String: Any])?["code"] as? Int == -32601)
    let broken = try #require(try answer("not json"))
    #expect((broken["error"] as? [String: Any])?["code"] as? Int == -32700)
  }

  @Test func aSleepingSitesCallerIsSentBackOnceTheSiteIsStarted() async throws {
    let asked = "GET /shop?page=2 HTTP/1.1\r\nHost: Shop.local:8443\r\nX-Forwarded-Proto: https"
    let woken = await Waker.answer(to: "\(asked)\r\n\r\n") { $0 == "shop.local" }
    #expect(woken.hasPrefix("HTTP/1.1 307 "))
    #expect(woken.contains("\r\nLocation: https://Shop.local:8443/shop?page=2\r\n"))
    let plain = await Waker.answer(
      to: "POST / HTTP/1.1\r\nhost: a.local\r\nX-Forwarded-Proto: http\r\n\r\n"
    ) { _ in true }
    #expect(plain.contains("\r\nLocation: http://a.local/\r\n"))
    for bad in [
      "", "GET / HTTP/1.1\r\n\r\n", "GET / HTTP/1.1\r\nHost: a.local/x\r\n\r\n",
      "GET /a\nX:y HTTP/1.1\r\nHost: a.local\r\n\r\n",
    ] {
      #expect(await Waker.answer(to: bad) { _ in true }.hasPrefix("HTTP/1.1 503 "))
    }
    #expect(await Waker.answer(to: "\(asked)\r\n\r\n") { _ in false }.hasPrefix("HTTP/1.1 503 "))

    let waker = try Waker { $0 == "nap.local" }
    defer { waker.stop() }
    let (_, response) = try await URLSession(
      configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil
    )
    .data(
      for: {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(waker.port)/x")!)
        request.setValue("nap.local", forHTTPHeaderField: "Host")
        return request
      }())
    #expect((response as? HTTPURLResponse)?.statusCode == 307)
  }
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest
  ) async -> URLRequest? { nil }
}
