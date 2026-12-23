import Foundation

// note: the Model Context Protocol over standard input and output, tools only; one JSON
// message per line. Resources, prompts and the HTTP transport are not offered.
public enum MCP {
  struct Tool {
    let name: String
    let description: String
    var properties: [(name: String, description: String)] = []
    var required: [String] = []
    let arguments: @Sendable ([String: Any]) -> [String]
  }

  static let versions = ["2025-06-18", "2025-03-26", "2024-11-05"]

  static func text(_ name: String, in given: [String: Any]) -> [String] {
    (given[name] as? String).map { [$0] } ?? []
  }

  static let tools = [
    Tool(
      name: "status",
      description: "Lists the sites with their addresses and folders, and the services with "
        + "their ports and whether each one runs.",
      arguments: { _ in ["status"] }),
    Tool(
      name: "start",
      description: "Starts a service, a site with the services it uses, or everything with "
        + "the name all.",
      properties: [("name", "A service or a site as status names it, such as mysql-8.4, or all")],
      required: ["name"], arguments: { ["start"] + text("name", in: $0) }),
    Tool(
      name: "stop",
      description: "Stops a service, a site and the services only it started, or everything "
        + "with the name all.",
      properties: [("name", "A service or a site as status names it, such as mysql-8.4, or all")],
      required: ["name"], arguments: { ["stop"] + text("name", in: $0) }),
    Tool(
      name: "logs", description: "The last 100 lines of a site's or a service's log.",
      properties: [("name", "A site's name or a service as status names it")],
      required: ["name"], arguments: { ["logs"] + text("name", in: $0) + ["--lines", "100"] }),
    Tool(
      name: "databases", description: "Lists the databases of every running database server.",
      arguments: { _ in ["db", "list"] }),
    Tool(
      name: "database_create", description: "Creates an empty database.",
      properties: [
        ("name", "Letters, digits and underscores"),
        ("server", "A database server as status names it; the first running one when left out"),
      ],
      required: ["name"],
      arguments: { ["db", "create"] + text("name", in: $0) + text("server", in: $0) }),
    Tool(
      name: "site_add",
      description: "Serves a folder of this Mac as a site at https://name.local.",
      properties: [
        ("folder", "The project folder's full path"),
        ("name", "The first part of the address; the folder's name when left out"),
      ],
      required: ["folder"],
      arguments: { ["site", "add"] + text("folder", in: $0) + text("name", in: $0) }),
    Tool(
      name: "site_new",
      description: "Makes a new project in the projects folder and serves it at "
        + "https://name.local. A language it needs is installed first, and the person at the "
        + "Mac is asked for each program.",
      properties: [
        ("framework", "One of: " + SiteTemplate.allCases.map(\.word).joined(separator: ", ")),
        ("name", "The new folder's name and the first part of the address"),
        (
          "web_server",
          "apache or nginx, for a PHP or a static site; as the Settings say when left out"
        ),
        (
          "database",
          "A database server as status names it, or none; as the Settings say when left out"
        ),
      ],
      required: ["framework", "name"],
      arguments: {
        ["site", "new"] + text("framework", in: $0) + text("name", in: $0)
          + text("web_server", in: $0).map { "--\($0.lowercased())" }
          + text("database", in: $0).flatMap { ["--database", $0] }
      }),
    Tool(
      name: "install",
      description: "Installs a program from the app's list, such as php 8.4 or mysql. The "
        + "person at the Mac is asked each time and may say no.",
      properties: [
        ("name", "The program, such as php, mysql, valkey or node"),
        ("line", "The version line, such as 8.4; the newest when left out"),
      ],
      required: ["name"],
      arguments: { ["install"] + text("name", in: $0) + text("line", in: $0) }),
  ]

  public static func answer(
    to line: Data, name: String, version: String, instructions: String? = nil,
    call: ([String]) -> ControlReply
  ) -> Data? {
    guard let message = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
      let method = message["method"] as? String
    else { return encoded(["id": NSNull(), "error": ["code": -32700, "message": "Parse error"]]) }
    guard let id = message["id"] else { return nil }
    let given = message["params"] as? [String: Any] ?? [:]
    var result: [String: Any]?
    switch method {
    case "initialize":
      let asked = given["protocolVersion"] as? String ?? ""
      var first: [String: Any] = [
        "protocolVersion": versions.contains(asked) ? asked : versions[0],
        "capabilities": ["tools": [String: Any]()],
        "serverInfo": ["name": name, "version": version],
      ]
      first["instructions"] = instructions
      result = first
    case "ping":
      result = [:]
    case "tools/list":
      result = [
        "tools": tools.map { tool in
          [
            "name": tool.name, "description": tool.description,
            "inputSchema": [
              "type": "object", "required": tool.required,
              "properties": Dictionary(
                uniqueKeysWithValues: tool.properties.map {
                  ($0.name, ["type": "string", "description": $0.description])
                }),
            ] as [String: Any],
          ] as [String: Any]
        }
      ]
    case "tools/call":
      if let tool = tools.first(where: { $0.name == given["name"] as? String }) {
        let reply = call(tool.arguments(given["arguments"] as? [String: Any] ?? [:]))
        result = [
          "content": [["type": "text", "text": reply.text]], "isError": reply.status != 0,
        ]
      }
    default:
      break
    }
    return encoded(
      result.map { ["id": id, "result": $0] }
        ?? ["id": id, "error": ["code": -32601, "message": "Not found: \(method)"]])
  }

  private static func encoded(_ message: [String: Any]) -> Data? {
    try? JSONSerialization.data(
      withJSONObject: message.merging(["jsonrpc": "2.0"]) { first, _ in first },
      options: [.sortedKeys, .withoutEscapingSlashes])
  }
}
