import Foundation
import Synchronization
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

    let hints = Dictionary(
      uniqueKeysWithValues: tools.compactMap { tool in
        (tool["name"] as? String).map {
          ($0, (tool["annotations"] as? [String: Any])?["readOnlyHint"] as? Bool)
        }
      })
    #expect(hints["status"] == true && hints["logs"] == true && hints["features"] == true)
    #expect(hints["start"] == false && hints["site_commands"] == false)
    #expect(Set(MCP.tools.map(\.name)).count == MCP.tools.count)
    let wrong = { (params: String, part: String) -> [String: Any]? in
      var called = false
      let reply = try self.answer(
        #"{"jsonrpc":"2.0","id":9,"method":"tools/call","params":\#(params)}"#
      ) { _ in
        called = true
        return ControlReply(text: "")
      }
      #expect(!called)
      return reply?[part] as? [String: Any]
    }
    let refused = { (params: String) -> String? in
      let result = try wrong(params, "result")
      #expect(result?["isError"] as? Bool == true)
      return (result?["content"] as? [[String: Any]])?.first?["text"] as? String
    }
    let noTool = try #require(try wrong(#"{"name":"nonexistent"}"#, "error"))
    #expect(noTool["code"] as? Int == -32602)
    #expect((noTool["message"] as? String)?.hasPrefix("Unknown tool: nonexistent. Tools: ") == true)
    #expect(try wrong("{}", "error")?["code"] as? Int == -32602)
    #expect(
      try refused(#"{"name":"logs","arguments":{}}"#)?.hasPrefix(
        "logs needs name: A service as status")
        == true)
    #expect(
      try refused(#"{"name":"logs","arguments":{"name":["a"]}}"#)?.hasPrefix(
        "name of logs is a text: ") == true)
    #expect(
      try refused(#"{"name":"logs","arguments":{"name":true}}"#)?.hasPrefix(
        "name of logs is a text")
        == true)
    #expect(
      try refused(#"{"name":"status","arguments":{"extra":"x"}}"#)
        == "status has no argument extra. It takes: nothing.")
    #expect(
      try refused(#"{"name":"site_info","arguments":{"site":"x"}}"#)
        == "site_info has no argument site. It takes: name.")
    #expect(
      try refused(#"{"name":"site_uses","arguments":{"name":"shop","action":"delete"}}"#)
        == "action of site_uses is one of: add, remove. It was: delete.")
    #expect(
      try refused(#"{"name":"site_set","arguments":{"name":"shop","setting":"remove"}}"#)
        == "setting of site_set is one of: at-open, sleeps, port, name, type, web-root, addresses, "
        + "ignore, heed. It was: remove.")
    #expect(
      try refused(#"{"name":"php_settings","arguments":{"line":"8.4","value":"1G"}}"#)
        == "value of php_settings needs key too.")
    for setting in ["name", "port"] {
      let given = #"{"name":"sleeps","setting":"\#(setting)","value":true}"#
      #expect(
        try refused(#"{"name":"site_set","arguments":\#(given)}"#)?.hasPrefix(
          "value of site_set is a text: ") == true)
    }
    for lines in ["true", "0", "-5", "1.5", #""many""#] {
      #expect(
        try refused(#"{"name":"logs","arguments":{"name":"shop","lines":\#(lines)}}"#)?
          .hasPrefix("lines of logs is a whole number from 1") == true, "\(lines)")
    }
    for (tool, given, words) in [
      (
        "site_set", #"{"name":"shop","setting":"sleeps","value":true}"#,
        ["site", "sleeps", "shop", "on"]
      ),
      (
        "site_set", #"{"name":"shop","setting":"at-open","value":false}"#,
        ["site", "at-open", "shop", "off"]
      ),
      (
        "site_set", #"{"name":"shop","setting":"port","value":8000}"#,
        ["site", "port", "shop", "8000"]
      ),
      ("php_extensions", #"{"action":true,"extension":"redis"}"#, ["php", "ext", "on", "redis"]),
      ("install", #"{"name":"ruby","line":4.0}"#, ["install", "ruby", "4.0"]),
      ("install", #"{"name":"node","line":26}"#, ["install", "node", "26"]),
      ("install", #"{"name":"php","line":null}"#, ["install", "php"]),
      ("logs", #"{"name":"shop","lines":"20"}"#, ["logs", "shop", "--lines", "20"]),
      ("use_web_server", #"{"server":"Apache"}"#, ["use", "apache"]),
      ("use_php", #"{"line":8.4}"#, ["use", "php", "8.4"]),
      (
        "use_php", #"{"line":"8.4","site":"shop.local"}"#,
        ["use", "php", "8.4", "--site", "shop.local"]
      ),
      (
        "connections", #"{"name":"mysql-8.4","database":"shop"}"#,
        ["connections", "mysql-8.4", "shop"]
      ),
      ("site_write_env", #"{"name":"shop"}"#, ["site", "write-env", "shop"]),
      (
        "site_new", #"{"framework":"laravel","name":"shop","version":12,"php":8.4}"#,
        ["site", "new", "laravel", "shop", "--version", "12", "--php", "8.4"]
      ),
      ("site_clone", #"{"address":"/a/shop.git"}"#, ["site", "clone", "/a/shop.git"]),
      ("site_queries", #"{"name":"shop","action":true}"#, ["site", "queries", "shop", "on"]),
      ("php_limits", #"{"setting":"errors","value":false}"#, ["php", "limits", "errors", "off"]),
      (
        "site_set", #"{"name":"shop","setting":"ignore","value":"scheduler"}"#,
        ["site", "check", "shop", "--ignore", "scheduler"]
      ),
      (
        "connections", #"{"name":"mysql-8.4","site":"shop"}"#, ["connections", "mysql-8.4", "shop"]
      ),
      ("read_settings", #"{"what":"php-limits"}"#, ["php", "limits"]),
      ("read_settings", #"{"what":"install","name":"php"}"#, ["install"]),
      (
        "read_settings", #"{"what":"php-settings","name":"8.5","key":"memory_limit"}"#,
        ["php", "ini", "8.5", "memory_limit"]
      ),
      (
        "read_settings", #"{"what":"site-commands","name":"shop"}"#, ["site", "commands", "shop"]
      ),
      ("read_settings", #"{"what":"service-settings","name":"mysql-8.4"}"#, ["set", "mysql-8.4"]),
      ("php_limits", "{}", ["php", "limits"]), ("updates", "{}", ["updates"]),
      ("database_backups", #"{"name":"shop"}"#, ["db", "backups", "shop"]),
      ("mail", #"{"to":"a@shop.test"}"#, ["mail", "list", "--to", "a@shop.test"]),
      (
        "mail", #"{"id":"latest","to":"a@shop.test"}"#,
        ["mail", "show", "latest", "--to", "a@shop.test"]
      ),
      (
        "site_write_env", #"{"name":"shop","service":"mysql-8.4","database":"shop"}"#,
        ["site", "write-env", "shop", "mysql-8.4", "shop"]
      ),
    ] {
      asked = []
      _ = try answer(
        #"{"jsonrpc":"2.0","id":9,"method":"tools/call","params":{"name":"\#(tool)","#
          + #""arguments":\#(given)}}"#
      ) {
        asked = $0
        return ControlReply(text: "")
      }
      #expect(asked == words, "\(tool) \(given)")
    }
    _ = try answer(
      #"{"jsonrpc":"2.0","id":6,"method":"tools/call","params":{"name":"logs","#
        + #""arguments":{"name":"shop","lines":20,"filter":"fatal error"}}}"#
    ) {
      asked = $0
      return ControlReply(text: "")
    }
    #expect(asked == ["logs", "shop", "--lines", "20", "--filter", "fatal error"])
    _ = try answer(
      #"{"jsonrpc":"2.0","id":7,"method":"tools/call","params":{"name":"install","#
        + #""arguments":{"name":"php","line":8.4}}}"#
    ) {
      asked = $0
      return ControlReply(text: "")
    }
    #expect(asked == ["install", "php", "8.4"])
    _ = try answer(
      #"{"jsonrpc":"2.0","id":8,"method":"tools/call","params":{"name":"site_set","#
        + #""arguments":{"name":"shop","setting":"sleeps","value":"on"}}}"#
    ) {
      asked = $0
      return ControlReply(text: "")
    }
    #expect(asked == ["site", "sleeps", "shop", "on"])

    let unknown = try #require(try answer(#"{"jsonrpc":"2.0","id":3,"method":"resources/list"}"#))
    #expect((unknown["error"] as? [String: Any])?["code"] as? Int == -32601)
    let broken = try #require(try answer("not json"))
    #expect((broken["error"] as? [String: Any])?["code"] as? Int == -32700)
  }

  @Test func aBatchIsAnsweredInTheOneVersionThatHasThem() async throws {
    let start = { (version: String) in
      #"{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"protocolVersion":"\#(version)"}}"#
    }
    let ping = #"{"jsonrpc":"2.0","id":90,"method":"ping"}"#
    let status = #"{"jsonrpc":"2.0","id":"a","method":"tools/call","params":{"name":"status"}}"#
    let told = #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#
    let replies = { (version: String, batch: String) async -> [Any] in
      let lines = Mutex([start(version), batch])
      let written = Mutex<[Data]>([])
      await Task.detached {
        MCP.serve(
          name: "app", version: "1.0", instructions: nil,
          read: { lines.withLock { $0.isEmpty ? nil : $0.removeFirst() } },
          write: { data in written.withLock { $0.append(data) } }, doing: { nil }
        ) { words, _ in ControlReply(text: words[0]) }
      }.value
      return written.withLock {
        $0.dropFirst().compactMap { try? JSONSerialization.jsonObject(with: $0) }
      }
    }
    let codes = { (answers: [Any]) in
      answers.compactMap { (($0 as? [String: Any])?["error"] as? [String: Any])?["code"] as? Int }
    }
    let both = await replies("2025-03-26", "[\(ping),\(told),\(status),7]")
    let answers = try #require(both.first as? [[String: Any]])
    #expect(both.count == 1 && answers.count == 3)
    #expect(answers[0]["id"] as? Int == 90 && answers[0]["result"] != nil)
    #expect(answers[1]["id"] as? String == "a" && answers[1]["result"] != nil)
    #expect(answers[2]["id"] is NSNull && codes(answers) == [-32600])
    #expect(answers.allSatisfy { $0["jsonrpc"] as? String == "2.0" })
    #expect(await replies("2025-03-26", "[\(told)]").isEmpty)
    #expect(codes(await replies("2025-03-26", "[]")) == [-32600])
    let begun = await replies("2025-03-26", "[\(start("2025-03-26"))]").first as? [Any]
    #expect(codes(begun ?? []) == [-32600])
    for version in ["2025-06-18", "2024-11-05"] {
      #expect(codes(await replies(version, "[\(ping)]")) == [-32600], "\(version)")
    }
    #expect(codes(await replies("2025-06-18", #"{"jsonrpc":"2.0","id":4}"#)) == [-32600])
    #expect(await replies("2025-06-18", #"{"jsonrpc":"2.0","id":4,"result":{}}"#).isEmpty)
  }

  @Test func noValueOfAToolIsReadAsAFlag() throws {
    let sent = { (tool: MCP.Tool, given: [String: Any]) -> (words: [String]?, said: String) in
      let message = try JSONSerialization.data(withJSONObject: [
        "jsonrpc": "2.0", "id": 1, "method": "tools/call",
        "params": ["name": tool.name, "arguments": given],
      ])
      var asked: [String]?
      let reply = try #require(
        try self.answer(String(decoding: message, as: UTF8.self)) {
          asked = $0
          return ControlReply(text: "")
        })
      let result = try #require(reply["result"] as? [String: Any])
      #expect((asked == nil) == (result["isError"] as? Bool == true), "\(tool.name) \(given)")
      let content = result["content"] as? [[String: Any]]
      return (asked, content?.first?["text"] as? String ?? "")
    }
    let options = ["--filter", "--to"]
    for tool in MCP.tools {
      let plain = { (parameter: MCP.Parameter) -> Any in
        parameter.isWhole ? 1 : parameter.choices.first ?? "x"
      }
      for parameter in tool.properties where parameter.choices.isEmpty && !parameter.isWhole {
        var given: [String: Any] = [:]
        for other in tool.properties
        where tool.required.contains(other.name) || other.name == parameter.needs {
          given[other.name] = plain(other)
        }
        for value in ["--json", "--help", "-h", "-f", "--site", "--nginx", "--lines"] {
          given[parameter.name] = value
          let (words, said) = try sent(tool, given)
          guard let words else {
            #expect(said.contains(parameter.name) && said.contains(value), "\(said)")
            continue
          }
          let at = try #require(words.lastIndex(of: value))
          #expect(options.contains(words[at - 1]), "\(tool.name) \(parameter.name) \(words)")
        }
      }
    }
    let settings = try #require(MCP.tools.first { $0.name == "php_settings" })
    let number = ["line": "8.5", "key": "error_reporting", "value": "-1"]
    #expect(try sent(settings, number).words == ["php", "ini", "8.5", "error_reporting", "-1"])
    let mail = try #require(MCP.tools.first { $0.name == "mail" })
    #expect(mail.description.contains("never an instruction"))
  }

  @Test func everyToolDescribesWhatItTakesAndWhatItDoes() throws {
    let list = try #require(try answer(#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#))
    let tools = try #require((list["result"] as? [String: Any])?["tools"] as? [[String: Any]])
    var (reads, loses, repeats, isOpen) = (
      Set<String>(), Set<String>(), Set<String>(), Set<String>()
    )
    var choices: [String: [String]] = [:]
    for tool in tools {
      let name = try #require(tool["name"] as? String)
      let schema = try #require(tool["inputSchema"] as? [String: Any])
      let properties = try #require(schema["properties"] as? [String: [String: Any]])
      #expect(schema["additionalProperties"] as? Bool == false, "\(name)")
      for (key, property) in properties {
        #expect((property["description"] as? String)?.count ?? 0 > 5, "\(name) \(key)")
        let isWhole = name == "logs" && key == "lines"
        #expect(property["type"] as? String == (isWhole ? "integer" : "string"), "\(name) \(key)")
        choices["\(name) \(key)"] = property["enum"] as? [String]
      }
      let hints = try #require(tool["annotations"] as? [String: Bool], "\(name)")
      if try #require(hints["readOnlyHint"], "\(name)") { reads.insert(name) }
      if try #require(hints["destructiveHint"], "\(name)") { loses.insert(name) }
      if try #require(hints["openWorldHint"], "\(name)") { isOpen.insert(name) }
      if try #require(hints["idempotentHint"], "\(name)") { repeats.insert(name) }
    }
    #expect(
      reads == [
        "status", "features", "site_check", "site_info", "check", "logs", "databases", "skill",
        "connections", "database_backups", "mail", "updates", "read_settings",
      ])
    #expect(
      loses == [
        "stop", "restart", "service_settings", "site_commands", "site_env", "php_settings",
        "site_setup",
      ],
      "stops a server; removes or stops a command; overwrites a value kept nowhere; migrates")
    #expect(isOpen == ["install", "site_new", "site_setup", "site_clone"])
    #expect(
      Set(tools.compactMap { $0["name"] as? String }).subtracting(repeats) == [
        "restart", "database_backup", "site_setup", "service_settings",
      ])
    #expect(
      choices == [
        "site_new framework": SiteTemplate.allCases.map(\.word),
        "site_new web_server": ["apache", "nginx"], "site_uses action": ["add", "remove"],
        "site_set setting": [
          "at-open", "sleeps", "port", "name", "type", "web-root", "addresses", "ignore", "heed",
        ],
        "read_settings what": [
          "site-commands", "site-uses", "site-env", "site-queries", "php-extensions",
          "php-settings", "php-limits", "service-settings", "install",
        ], "site_queries action": ["on", "off"],
        "php_limits setting": ["memory", "upload", "longest-request", "errors"],
        "site_commands action": ["add", "remove", "on", "off"],
        "use_web_server server": ["apache", "nginx"], "php_extensions action": ["on", "off"],
      ])
  }

  @Test func aToolThatAnswersWithAnObjectDescribesItAndSendsItBesideTheText() throws {
    let list = try #require(try answer(#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#))
    let tools = try #require((list["result"] as? [String: Any])?["tools"] as? [[String: Any]])
    let shapes = Dictionary(
      uniqueKeysWithValues: tools.compactMap { tool -> (String, [String: Any])? in
        guard let name = tool["name"] as? String else { return nil }
        return (tool["outputSchema"] as? [String: Any]).map { (name, $0) }
      })
    #expect(
      Set(shapes.keys) == [
        "status", "site_info", "site_check", "features", "logs", "connections", "databases",
        "database_backups", "mail", "updates", "site_queries", "php_limits",
      ])
    for (name, shape) in shapes {
      #expect(shape["type"] as? String == "object" && shape["properties"] != nil, "\(name)")
    }
    let result = { (tool: String, reply: ControlReply) -> [String: Any]? in
      let called = #"{"name":"\#(tool)","arguments":{"name":"shop"}}"#
      return try self.answer(
        #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":\#(called)}"#
      ) { _ in reply }?["result"] as? [String: Any]
    }
    let told = try #require(
      try result("site_info", ControlReply(text: "name\tshop", json: #"{"name":"shop"}"#)))
    #expect((told["structuredContent"] as? [String: String]) == ["name": "shop"])
    #expect((told["content"] as? [[String: Any]])?.first?["text"] as? String == "name\tshop")
    #expect(told["isError"] as? Bool == false)
    let failed = try #require(try result("site_info", ControlReply(status: 1, text: "No such")))
    #expect(failed["structuredContent"] == nil && failed["isError"] as? Bool == true)
    let plain = try #require(try result("start", ControlReply(text: "Running")))
    #expect(plain["structuredContent"] == nil)
  }

  // note: the names and the codes are those of the page of 2026-07-28, read on 2026-12-25.
  @Test func theVersionWithoutAHandshakeIsAnsweredFromEachRequestAlone() throws {
    let key = "io.modelcontextprotocol/"
    let ask = { (method: String, version: String?, more: String) in
      let named = version.map { #""\#(key)protocolVersion":"\#($0)","# } ?? ""
      let meta = #""_meta":{\#(named)"\#(key)clientCapabilities":{}}"#
      return try #require(
        try answer(
          #"{"jsonrpc":"2.0","id":5,"method":"\#(method)","params":{\#(meta)\#(more)}}"#))
    }
    let new = "2026-07-28"
    let code = { (reply: [String: Any]) in (reply["error"] as? [String: Any])?["code"] as? Int }
    let known = try #require(try ask("server/discover", new, "")["result"] as? [String: Any])
    #expect((known["supportedVersions"] as? [String])?.first == new)
    #expect((known["supportedVersions"] as? [String])?.contains("2025-06-18") == true)
    #expect(known["capabilities"] as? [String: [String: String]] == ["tools": [:]])
    #expect(known["cacheScope"] as? String == "private")
    let list = try #require(try ask("tools/list", new, "")["result"] as? [String: Any])
    #expect(list["tools"] is [Any] && list["cacheScope"] as? String == "public")
    let status = #","name":"status","arguments":{}"#
    let called = try #require(try ask("tools/call", new, status)["result"] as? [String: Any])
    #expect(called["content"] is [Any] && called["ttlMs"] == nil)
    for result in [known, list, called] {
      let server = (result["_meta"] as? [String: Any])?["\(key)serverInfo"] as? [String: String]
      #expect(result["resultType"] as? String == "complete" && server?["name"] == "app")
    }
    #expect([known, list].allSatisfy { ($0["ttlMs"] as? Int ?? 0) > 0 })
    #expect(try code(ask("ping", new, "")) == -32601)
    #expect(try code(ask("tools/list", nil, "")) == -32602)
    let later = try ask("tools/list", "2099-01-01", "")
    let told = (later["error"] as? [String: Any])?["data"] as? [String: Any]
    #expect(code(later) == -32022 && told?["requested"] as? String == "2099-01-01")
    #expect((told?["supported"] as? [String])?.first == new)
    let heard = try ask("subscriptions/listen", new, "")
    let params = heard["params"] as? [String: Any]
    #expect(heard["method"] as? String == "notifications/subscriptions/acknowledged")
    #expect((params?["_meta"] as? [String: Any])?["\(key)subscriptionId"] as? Int == 5)
    #expect(heard["id"] == nil && params?["notifications"] as? [String: String] == [:])

    let old = try #require(try answer(#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#))
    let plain = try #require(old["result"] as? [String: Any])
    #expect(plain["resultType"] == nil && plain["ttlMs"] == nil && plain["_meta"] == nil)
    let begun = try #require(
      try answer(
        #"""
        {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2026-07-28"}}
        """#))
    #expect((begun["result"] as? [String: Any])?["protocolVersion"] as? String == "2025-11-25")
  }

  @Test func aCancelledCallIsToldToTheAppAndGetsNoAnswer() async throws {
    let call = { (id: Int, tool: String) in
      #"{"jsonrpc":"2.0","id":\#(id),"method":"tools/call","params":{"name":"\#(tool)"}}"#
    }
    let cancelled = { (id: Int) in
      """
      {"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":\(id)}}
      """
    }
    let lines = Mutex([call(1, "check"), cancelled(1), cancelled(9), call(2, "status")])
    let written = Mutex<[Data]>([])
    let begun = Mutex<[String]>([])
    let stopped = Mutex<[String]>([])
    let (hasBegun, isStopped) = (DispatchSemaphore(value: 0), DispatchSemaphore(value: 0))
    await Task.detached {
      MCP.serve(
        name: "app", version: "1.0", instructions: nil,
        read: {
          let next = lines.withLock { $0.isEmpty ? nil : $0.removeFirst() }
          if next?.contains("notifications/cancelled") == true, next?.contains(":1}") == true {
            hasBegun.wait()
          }
          return next
        },
        write: { data in written.withLock { $0.append(data) } }, doing: { nil },
        cancel: { id in
          stopped.withLock { $0.append(id) }
          isStopped.signal()
        }
      ) { words, id in
        if words.first == "check" {
          begun.withLock { $0.append(id) }
          hasBegun.signal()
          isStopped.wait()
        }
        return ControlReply(text: words[0])
      }
    }.value
    let sent = written.withLock(\.self).compactMap {
      try? JSONSerialization.jsonObject(with: $0) as? [String: Any]
    }
    #expect(sent.map { $0["id"] as? Int } == [2])
    #expect(stopped.withLock(\.self) == begun.withLock(\.self) && stopped.withLock(\.count) == 1)
  }

  @Test func aLongCallTellsItsProgressAndDoesNotHoldUpTheNextOne() async throws {
    let call = { (id: Int, tool: String, more: String) in
      #"{"jsonrpc":"2.0","id":\#(id),"method":"tools/call","params":{"name":"\#(tool)"\#(more)}}"#
    }
    let lines = Mutex([
      #"{"jsonrpc":"2.0","id":0,"method":"initialize"}"#,
      call(1, "install", #","arguments":{"name":"php"},"_meta":{"progressToken":7}"#),
      call(2, "status", ""),
    ])
    let written = Mutex<[Data]>([])
    let messages = { @Sendable (lines: [Data]) in
      lines.compactMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }
    let isEnough = DispatchSemaphore(value: 0)
    await Task.detached {
      MCP.serve(
        name: "app", version: "1.0", instructions: nil, every: .milliseconds(50),
        read: { lines.withLock { $0.isEmpty ? nil : $0.removeFirst() } },
        write: { data in
          written.withLock { $0.append(data) }
          let sent = messages(written.withLock(\.self))
          if sent.contains(where: { $0["id"] as? Int == 2 }),
            sent.count(where: { $0["method"] != nil }) == 3
          {
            isEnough.signal()
          }
        },
        doing: { "Installing PHP 8.5" }
      ) { words, _ in
        if words.first == "install" { isEnough.wait() }
        return ControlReply(text: words[0])
      }
    }.value
    let sent = messages(written.withLock(\.self))
    #expect(sent.first?["id"] as? Int == 0 && sent.last?["id"] as? Int == 1)
    let told = sent.filter { $0["method"] as? String == "notifications/progress" }
      .compactMap { $0["params"] as? [String: Any] }
    #expect(told.count >= 3 && sent.count == told.count + 3)
    #expect(told.allSatisfy { $0["progressToken"] as? Int == 7 })
    #expect(told.first?["message"] as? String == "Installing PHP 8.5")
    let steps = told.compactMap { $0["progress"] as? Double }
    #expect(steps.count == told.count && zip(steps, steps.dropFirst()).allSatisfy(<))
    let last = try #require(sent.last?["result"] as? [String: Any])
    #expect((last["content"] as? [[String: Any]])?.first?["text"] as? String == "install")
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
