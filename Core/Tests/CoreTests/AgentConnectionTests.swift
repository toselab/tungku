import Foundation
import Testing

@testable import Core

@Suite struct AgentConnectionTests {
  @Test func anAgentsFileGetsOnlyTheAppsEntryAndLosesOnlyThat() throws {
    let files = FileManager.default
    let home = files.temporaryDirectory.appending(path: "a g \(UUID().uuidString.prefix(8))")
    defer { try? files.removeItem(at: home) }
    try files.createDirectory(at: home, withIntermediateDirectories: true)
    #expect(AgentConnection.found(home: home, programFolders: []).isEmpty)

    let cursor = home.appending(path: ".cursor")
    let desktop = home.appending(path: "Library/Application Support/Claude")
    let bin = home.appending(path: "bin")
    for folder in [cursor, desktop, bin] {
      try files.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    try #"{"mcpServers": {"other": {"command": "x"}}, "kept": [1, 2]}"#
      .write(to: cursor.appending(path: "mcp.json"), atomically: true, encoding: .utf8)
    let record = home.appending(path: "calls")
    let claude = bin.appending(path: "claude")
    try """
    #!/bin/sh
    echo "$@" >> "\(record.path)"
    [ "$2" = get ] && [ ! -e "\(home.path)/added" ] && exit 1
    [ "$2" = add ] && touch "\(home.path)/added"
    [ "$2" = remove ] && rm -f "\(home.path)/added"
    exit 0

    """.write(to: claude, atomically: true, encoding: .utf8)
    try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: claude.path)

    let found = AgentConnection.found(home: home, programFolders: [bin])
    #expect(found.map(\.title) == ["Claude Code", "Cursor", "Claude desktop app"])
    for agent in found {
      #expect(!agent.isConnected("app"))
      try agent.connect("app", to: "/a b/app")
      #expect(agent.isConnected("app"))
    }
    let read = { (file: URL) in
      try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]
    }
    let ofCursor = try #require(try read(cursor.appending(path: "mcp.json")))
    let servers = try #require(ofCursor["mcpServers"] as? [String: [String: Any]])
    #expect(servers["other"]?["command"] as? String == "x" && ofCursor["kept"] as? [Int] == [1, 2])
    #expect(servers["app"]?["command"] as? String == "/a b/app")
    #expect(servers["app"]?["type"] as? String == "stdio")
    let ofDesktop = try #require(try read(desktop.appending(path: "claude_desktop_config.json")))
    let entry = (ofDesktop["mcpServers"] as? [String: [String: Any]])?["app"]
    #expect(entry?["args"] as? [String] == ["mcp"] && entry?["type"] == nil)
    #expect(
      try String(contentsOf: record, encoding: .utf8).contains(
        "mcp add --scope user --transport stdio app -- /a b/app mcp"))

    for agent in found {
      try agent.disconnect("app")
      #expect(!agent.isConnected("app"))
    }
    let after = try #require(try read(cursor.appending(path: "mcp.json")))
    #expect((after["mcpServers"] as? [String: Any])?.keys.sorted() == ["other"])

    try "not json".write(
      to: cursor.appending(path: "mcp.json"), atomically: true, encoding: .utf8)
    #expect(throws: AgentProblem.self) { try found[1].connect("app", to: "/x") }
    #expect(
      try String(contentsOf: cursor.appending(path: "mcp.json"), encoding: .utf8) == "not json")
  }

  @Test func codexGeminiAndCopilotAreConnectedEachByItsOwnMeans() throws {
    let files = FileManager.default
    let home = files.temporaryDirectory.appending(path: "a n \(UUID().uuidString.prefix(8))")
    defer { try? files.removeItem(at: home) }
    let (bin, gemini) = (home.appending(path: "bin"), home.appending(path: ".gemini"))
    for folder in [bin, gemini, home.appending(path: "Library/Application Support/Code")] {
      try files.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    try #"{"theme": "x"}"#
      .write(to: gemini.appending(path: "settings.json"), atomically: true, encoding: .utf8)
    let record = home.appending(path: "calls")
    let codex = bin.appending(path: "codex")
    try """
    #!/bin/sh
    echo "$@" >> "\(record.path)"
    [ "$2" = get ] && [ ! -e "\(home.path)/added" ] && exit 1
    [ "$2" = add ] && touch "\(home.path)/added"
    [ "$2" = remove ] && rm -f "\(home.path)/added"
    exit 0

    """.write(to: codex, atomically: true, encoding: .utf8)
    try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: codex.path)

    let found = AgentConnection.found(home: home, programFolders: [bin])
    #expect(found.map(\.title) == ["Codex", "Gemini CLI", "GitHub Copilot (VS Code, CLI)"])
    for agent in found {
      #expect(!agent.isConnected("app"))
      try agent.connect("app", to: "/a b/app")
      #expect(agent.isConnected("app"))
    }
    let servers = { (file: URL) in
      let whole = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]
      return (whole, whole?["mcpServers"] as? [String: [String: Any]])
    }
    let ofGemini = try servers(gemini.appending(path: "settings.json"))
    #expect(ofGemini.0?["theme"] as? String == "x")
    #expect(ofGemini.1?["app"]?["command"] as? String == "/a b/app")
    #expect(ofGemini.1?["app"]?["type"] == nil)
    let ofCopilot = try servers(home.appending(path: ".copilot/mcp-config.json")).1?["app"]
    #expect(ofCopilot?["type"] as? String == "stdio" && ofCopilot?["tools"] as? [String] == ["*"])
    #expect(ofCopilot?["args"] as? [String] == ["mcp"])
    #expect(
      try String(contentsOf: record, encoding: .utf8).contains("mcp add app -- /a b/app mcp"))

    for agent in found {
      try agent.disconnect("app")
      #expect(!agent.isConnected("app"))
    }
    #expect(try String(contentsOf: record, encoding: .utf8).contains("mcp remove app\n"))
    #expect(try servers(gemini.appending(path: "settings.json")).0?["theme"] as? String == "x")
  }
}

@Suite struct AgentSkillTests {
  @Test func aSkillsNameHoldsItsLanguageAndVersionInTheLettersASkillMayHave() {
    #expect(
      AgentSkill.name(command: "hearth", language: "zh-Hans", version: "1.0")
        == "hearth-zh-hans-v1-0")
    #expect(
      AgentSkill.line("hearth", "status", "what runs")
        == "hearth status                      what runs")
    #expect(AgentSkill.line("hearth", String(repeating: "x", count: 40), "m").hasSuffix("x m"))
    #expect(AgentSkill.instructions(app: "Hearth", skills: "/d/skill").hasSuffix(": /d/skill"))
  }

  @Test func aSkillIsLinkedForAnAgentAndOnlyTheAppsOwnLinksAreTakenAway() throws {
    let files = FileManager.default
    let home = files.temporaryDirectory.appending(path: "a s \(UUID().uuidString.prefix(8))")
    defer { try? files.removeItem(at: home) }
    let ours = home.appending(path: "data/skill")
    let (first, second) = (ours.appending(path: "app-en-v1-0"), ours.appending(path: "app-bn-v1-1"))
    let skills = home.appending(path: "agent/skills")
    let (mine, elsewhere) = (skills.appending(path: "mine"), home.appending(path: "elsewhere"))
    for folder in [first, second, mine, elsewhere] {
      try files.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    try files.createSymbolicLink(
      at: skills.appending(path: "theirs"), withDestinationURL: elsewhere)
    let agent = AgentConnection(
      title: "Agent", means: .command(URL(filePath: "/usr/bin/true")), skills: skills)
    let names = { try files.contentsOfDirectory(atPath: skills.path).sorted() }

    try agent.link(first, of: ours)
    #expect(try names() == ["app-en-v1-0", "mine", "theirs"])
    #expect(
      try files.destinationOfSymbolicLink(atPath: skills.appending(path: "app-en-v1-0").path)
        == first.path)
    try agent.link(second, of: ours)
    #expect(try names() == ["app-bn-v1-1", "mine", "theirs"])
    #expect(agent.links(into: ours).map(\.lastPathComponent) == ["app-bn-v1-1"])
    agent.unlink(from: ours)
    #expect(try names() == ["mine", "theirs"])

    try files.createDirectory(
      at: skills.appending(path: "app-en-v1-0"), withIntermediateDirectories: true)
    try agent.link(first, of: ours)
    #expect(agent.links(into: ours).isEmpty)
    let without = AgentConnection(title: "Other", means: .command(URL(filePath: "/usr/bin/true")))
    try without.link(first, of: ours)
    #expect(without.links(into: ours).isEmpty)
  }
}
