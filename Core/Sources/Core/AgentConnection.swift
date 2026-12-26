import Foundation

public struct AgentProblem: LocalizedError, Equatable {
  public let message: String
  public var errorDescription: String? { message }
}

// note: an AI agent is connected by its own means, and only the entry with the app's name is
// written or taken out: Claude Code and Codex through their own `mcp` command, Cursor, the
// Claude desktop app, Gemini CLI and GitHub Copilot (VS Code and its CLI share one file)
// through the JSON file each keeps its MCP servers in. Their makers' pages were read on
// 2026-12-18 and 2026-12-22, Codex's `get` and `remove` in its source; another agent gets the
// lines to paste.
public struct AgentConnection: Identifiable, Sendable {
  public enum Means: Sendable, Equatable {
    case file(URL, namesType: Bool, namesTools: Bool = false)
    case command(URL)
    case codex(URL)
  }

  public let title: String
  public let means: Means
  public var skills: URL?
  public var id: String { title }

  public static func found(home: URL, programFolders: [URL]? = nil) -> [AgentConnection] {
    let files = FileManager.default
    let folders =
      programFolders
      ?? [
        home.appending(path: ".local/bin"), home.appending(path: ".claude/local"),
        URL(filePath: "/opt/homebrew/bin"), URL(filePath: "/usr/local/bin"),
      ]
    let program = { (name: String) in
      folders.map { $0.appending(path: name) }.first { files.isExecutableFile(atPath: $0.path) }
    }
    // note: Claude Code's editor extension brings the same program inside its own folder
    // (seen on this Mac, 2026-12-24): a person who has only the extension is connected by it.
    var inEditors: [(name: String, program: URL)] = []
    for editor in [".vscode", ".vscode-oss", ".vscode-insiders", ".cursor", ".windsurf"] {
      let extensions = home.appending(path: "\(editor)/extensions")
      for name in (try? files.contentsOfDirectory(atPath: extensions.path)) ?? []
      where name.hasPrefix("anthropic.claude-code-") {
        let program = extensions.appending(path: "\(name)/resources/native-binary/claude")
        if files.isExecutableFile(atPath: program.path) { inEditors.append((name, program)) }
      }
    }
    let bundled = inEditors.max {
      $0.name.compare($1.name, options: .numeric) == .orderedAscending
    }?.program
    let claude = program("claude") ?? bundled
    let gemini = home.appending(path: ".gemini")
    let copilot = home.appending(path: ".copilot")
    let cursor = home.appending(path: ".cursor")
    let desktop = home.appending(path: "Library/Application Support/Claude")
    let exists = { (folder: URL) in files.fileExists(atPath: folder.path) }
    return
      (claude.map {
        [
          AgentConnection(
            title: "Claude Code", means: .command($0),
            skills: home.appending(path: ".claude/skills"))
        ]
      } ?? [])
      + (exists(cursor)
        ? [
          AgentConnection(
            title: "Cursor", means: .file(cursor.appending(path: "mcp.json"), namesType: true))
        ] : [])
      + (exists(desktop)
        ? [
          AgentConnection(
            title: "Claude desktop app",
            means: .file(
              desktop.appending(path: "claude_desktop_config.json"), namesType: false))
        ] : [])
      + (program("codex").map { [AgentConnection(title: "Codex", means: .codex($0))] } ?? [])
      + (exists(gemini)
        ? [
          AgentConnection(
            title: "Gemini CLI",
            means: .file(gemini.appending(path: "settings.json"), namesType: false))
        ] : [])
      + (exists(copilot) || exists(home.appending(path: "Library/Application Support/Code"))
        ? [
          AgentConnection(
            title: "GitHub Copilot (VS Code, CLI)",
            means: .file(
              copilot.appending(path: "mcp-config.json"), namesType: true, namesTools: true))
        ] : [])
  }

  public func isConnected(_ name: String) -> Bool {
    switch means {
    case .file(let file, _, _): (try? Self.read(file))?.servers[name] != nil
    case .command(let program), .codex(let program):
      (try? Self.run(program, ["mcp", "get", name])) != nil
    }
  }

  public func connect(_ name: String, to command: String) throws {
    switch means {
    case .file(let file, let namesType, let namesTools):
      var (whole, servers) = try Self.read(file)
      var entry: [String: Any] = ["command": command, "args": ["mcp"]]
      if namesType { entry["type"] = "stdio" }
      if namesTools { entry["tools"] = ["*"] }
      servers[name] = entry
      whole["mcpServers"] = servers
      try Self.write(whole, to: file)
    case .command(let claude):
      _ = try? Self.run(claude, ["mcp", "remove", name, "--scope", "user"])
      try Self.run(
        claude,
        ["mcp", "add", "--scope", "user", "--transport", "stdio", name, "--", command, "mcp"])
    case .codex(let codex):
      _ = try? Self.run(codex, ["mcp", "remove", name])
      try Self.run(codex, ["mcp", "add", name, "--", command, "mcp"])
    }
  }

  public func disconnect(_ name: String) throws {
    switch means {
    case .file(let file, _, _):
      var (whole, servers) = try Self.read(file)
      guard servers[name] != nil else { return }
      servers[name] = nil
      whole["mcpServers"] = servers
      try Self.write(whole, to: file)
    case .command(let claude):
      try Self.run(claude, ["mcp", "remove", name, "--scope", "user"])
    case .codex(let codex): try Self.run(codex, ["mcp", "remove", name])
    }
  }

  // note: a skill reaches an agent as a link in the agent's own folder of skills that points
  // at the app's copy; only links that point into the app's folder are ever replaced or taken
  // away. Claude Code's page says such an entry may be a link (read 2026-12-22); an agent whose
  // maker says nothing of links gets none.
  public func links(into ours: URL) -> [URL] {
    guard let skills else { return [] }
    let files = FileManager.default
    return ((try? files.contentsOfDirectory(at: skills, includingPropertiesForKeys: nil)) ?? [])
      .filter {
        (try? files.destinationOfSymbolicLink(atPath: $0.path))?.hasPrefix(ours.path + "/") == true
      }
  }

  public func link(_ skill: URL, of ours: URL) throws {
    guard let skills else { return }
    let files = FileManager.default
    try files.createDirectory(at: skills, withIntermediateDirectories: true)
    unlink(from: ours)
    let link = skills.appending(path: skill.lastPathComponent)
    guard !files.fileExists(atPath: link.path) else { return }
    try files.createSymbolicLink(at: link, withDestinationURL: skill)
  }

  public func unlink(from ours: URL) {
    for link in links(into: ours) { try? FileManager.default.removeItem(at: link) }
  }

  private static func read(_ file: URL) throws -> (whole: [String: Any], servers: [String: Any]) {
    guard let data = try? Data(contentsOf: file),
      !data.allSatisfy({ $0 == 0x20 || $0 == 0x0A || $0 == 0x0D || $0 == 0x09 })
    else { return ([:], [:]) }
    guard let whole = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      whole["mcpServers"] == nil || whole["mcpServers"] is [String: Any]
    else {
      throw AgentProblem(
        message: localized(
          """
          \(file.lastPathComponent) is not written the way its agent writes it; \
          nothing was changed.
          """))
    }
    return (whole, whole["mcpServers"] as? [String: Any] ?? [:])
  }

  private static func write(_ whole: [String: Any], to file: URL) throws {
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try JSONSerialization.data(
      withJSONObject: whole, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    ).write(to: file, options: .atomic)
  }

  @discardableResult private static func run(_ program: URL, _ arguments: [String]) throws
    -> String
  {
    var environment = ProcessInfo.processInfo.environment
    environment["PATH"] =
      "\(program.deletingLastPathComponent().path):/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
    return try Tool.run(program.path, arguments, environment: environment)
  }
}
