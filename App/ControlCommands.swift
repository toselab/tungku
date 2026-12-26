import AppKit
import Core
import Foundation

// note: set for the whole of one answer, so a reason or a next step is worded for its caller:
// the command for a person in Terminal, the tool with its arguments for an agent.
enum Caller {
  @TaskLocal static var isAgent = false
  @TaskLocal static var call: OpenCall?
}

// note: a call an agent cancels ends a question to the person, a download of a program and the
// step of a setup that runs; what else is under way (a start, a clone, a new project) goes to
// its end, since half of it would be left behind.
@MainActor final class OpenCall {
  private var isCancelled = false
  private var stops: [() -> Void] = []

  func cancel() {
    isCancelled = true
    for stop in stops { stop() }
  }

  func ends<Value, Failure>(_ work: Task<Value, Failure>) {
    stops.append { work.cancel() }
    if isCancelled { work.cancel() }
  }
}

extension AppModel {
  static var usage: [(words: String, meaning: String)] { groups.flatMap(\.lines) }

  static let groups: [(title: String, lines: [(words: String, meaning: String)])] = [
    (
      "Sites",
      [
        ("site add <folder> [name]", "serve a folder at https://name.local"),
        (
          "site new <framework> <name>",
          "make a new project and serve it; alone it prints the frameworks and the options"
        ),
        (
          "site clone <address> [name]",
          "clone a project from Git into the projects folder, serve it and say what it still needs"
        ),
        ("site info <site> [--json]", "a site's settings, what it uses and its commands"),
        (
          "site check <site> [--ignore kind] [--heed kind] [--json]",
          "what a site needs and lacks, each with its command; --ignore sets a kind aside"
        ),
        ("site setup <site>", "install the packages and build what a cloned project still needs"),
        (
          "site queries <site> [on|off] [--json]",
          "a site's slowest addresses; on records the database queries of its next requests"
        ),
        ("site uses <name> [add|remove <service>]", "what a site's Start starts, or change it"),
        (
          "site commands <site> [add <name> <command>|remove|on|off <name>]",
          "what is kept running while a site is started, such as a queue worker or a scheduler"
        ),
        (
          "site env <site> [KEY=VALUE…]",
          "a site's own values; KEY= removes one, alone it prints them"
        ),
        (
          "site write-env <site> [service [database]]",
          "write the connections into the project's .env; a copy of the file is kept"
        ),
        (
          "site port <site> [port|none]",
          "the port of a site's own server, or none for files and PHP"
        ),
        (
          "site type <site> [php|files|app]",
          "what serves a site: PHP, the web server alone, or a server of its own"
        ),
        ("site web-root <site> [folder|none]", "the folder inside the site that browsers see"),
        (
          "site addresses <site> [addresses|none]",
          "more addresses of a site, with commas, such as api.shop.local"
        ),
        ("site name <site> [words]", "the name shown in the sidebar; without words it is printed"),
        ("site at-open <name> [on|off]", "start the site when \(appName) opens"),
        ("site sleeps <name> [on|off]", "stop the site when unused, start it at a request"),
        ("site remove <name>", "stop serving a site; its folder stays"),
        ("use <apache|nginx> [site]", "set the web server of a site, or of this folder's site"),
        ("open <site>", "open a site in the browser, started first when it is not running"),
      ]
    ),
    (
      "Services",
      [
        (
          "start <service|site|all>",
          "start a service, such as mysql-8.4, or a site with what it uses"
        ),
        ("stop <service|site|all>", "stop a service, or a site and the services only it started"),
        ("restart <service|site>", "stop and start a service or a site"),
        (
          "logs <site|service|php-line> [-f] [--json] [--lines n] [--filter text]",
          "the end of a log; -f keeps following it, --filter keeps the lines with a text"
        ),
        (
          "connections <service|site> [database|site] [--json]",
          "host, port, user and password of a server, and its lines for .env"
        ),
        (
          "set <service> [setting [choice]]",
          "a service's settings with their choices, or change one; port is one of them"
        ),
        ("mail", "open the caught mail"),
        ("mail list [--to text] [--json]", "the newest caught mail, or only that to an address"),
        (
          "mail show <id|latest> [--to text] [--json]", "one caught mail with its text and links"
        ),
      ]
    ),
    (
      "Databases",
      [
        ("db list [--json]", "databases of the running database servers"),
        ("db create <name> [server]", "make an empty database"),
        ("db backup <name> [server]", "save a backup and print its file"),
        ("db backups [name] [server] [--json]", "the backups there are, the newest first"),
      ]
    ),
    (
      "Languages",
      [
        ("use php <line> [--site site]", "set the PHP version of a site, or of this folder's site"),
        ("php ext [on|off <name>] [line]", "the extensions of a PHP version, or switch one"),
        (
          "php limits [memory|upload|longest-request|errors <value>] [--json]",
          "the limits of every PHP version in MB and seconds, or set one"
        ),
        (
          "php ini <line> [key [value]]",
          "your own php.ini lines of a PHP version; read or set one"
        ),
      ]
    ),
    (
      "AI agents",
      [
        ("connect [agent]", "the AI agents found on this Mac, or connect one"),
        ("mcp", "serve AI agents over standard input and output"),
        ("skill", "where the skill for AI agents is"),
        (
          "site note <site> [remove]",
          "write a few lines for AI agents into the folder's AGENTS.md, or take them out"
        ),
      ]
    ),
    (
      "The app",
      [
        ("status [--json]", "sites and services, tab-separated, with what runs"),
        (
          "features [part] [--json]",
          "all that \(appName) can do here, each with its command, and what is not offered"
        ),
        (
          "list [--json]",
          "sites, services, PHP versions, languages and what install offers, from the files"
        ),
        (
          "install [name] [line]",
          "install from the list, such as php 8.4; alone it prints the list"
        ),
        (
          "update [name] [line]",
          "install the newer versions and builds the list has, for all that is installed or for one"
        ),
        ("updates [--json]", "the installed programs that have a newer version or build"),
        ("remove <name> [line]", "remove an installed program, such as php 8.3; its data stays"),
        ("check", "check the setup of this Mac"),
        ("version", "this copy's version"),
        ("help [command]", "this list, or the lines of one command"),
        ("quit", "stop every service and quit"),
      ]
    ),
  ]

  static func verbs(of words: String) -> [String] {
    words.split(separator: " ").map(String.init)
      .prefix { !$0.hasPrefix("<") && !$0.hasPrefix("[") }
  }

  static func lines(of commands: [String]) -> String {
    usage.filter { verbs(of: $0.words).starts(with: commands) }
      .map { AgentSkill.line(appName.lowercased(), $0.words, $0.meaning) }.joined(separator: "\n")
  }

  static var help: String {
    groups.map { title, lines in
      let width = min(40, lines.map(\.words.count).max() ?? 0) + 2
      return
        ([title]
        + lines.map {
          "  " + AgentSkill.line(appName.lowercased(), $0.words, $0.meaning, width: width)
        }).joined(separator: "\n")
    }.joined(separator: "\n\n")
  }

  static func unknown(_ words: [String]) -> ControlReply {
    let distance = { (command: [String]) in
      words.prefix(command.count).joined(separator: " ")
        .difference(from: command.joined(separator: " ")).count
    }
    let nearest = usage.map { verbs(of: $0.words) }.min { distance($0) < distance($1) }
    let known = lines(of: Array(words.prefix(1)))
    let asked = words.prefix(known.isEmpty ? 1 : 2).joined(separator: " ")
    let advice = nearest.flatMap {
      distance($0) < 3 ? " Did you mean \($0.joined(separator: " "))?" : nil
    }
    return ControlReply(
      status: 64,
      text: "Not a command: \(asked).\(advice ?? "")"
        + (known.isEmpty ? " Try help." : " Known:\n\(known)"))
  }

  // note: the words a command takes are read from its line in usage; the commands named here
  // end in words of the person's own or check their words themselves.
  private static func row(of words: [String]) -> String? {
    usage.filter { words.starts(with: verbs(of: $0.words)) }
      .max { verbs(of: $0.words).count < verbs(of: $1.words).count }?.words
  }

  private static var option: Regex<(Substring, Substring, Substring?)> {
    /\[(--?[a-z]+)( [a-z]+)?\]/
  }

  private static func options(of words: [String]) -> [String: Bool] {
    let ofNewSite = ["--database": true, "--version": true, "--php": true]
    return Dictionary(
      uniqueKeysWithValues: (row(of: words) ?? "").matches(of: option).map {
        (String($0.1), $0.2 != nil)
      }
    ).merging(words.starts(with: ["site", "new"]) ? ofNewSite : [:]) { $1 }
  }

  // note: read from left to right: what follows an option that takes a value is that value, also
  // when it looks like an option itself.
  static func parts(
    of words: [String]
  ) -> (values: [String: String], flags: [String: Int], places: [Int], words: [String]) {
    let options = options(of: words)
    var (values, flags, places, at) = ([String: String](), [String: Int](), [Int](), 0)
    while at < words.count {
      let takesValue = options[words[at]]
      if takesValue == true, at + 1 < words.count {
        values[words[at]] = words[at + 1]
        at += 1
      } else if takesValue == false {
        flags[words[at]] = at
      } else {
        places.append(at)
      }
      at += 1
    }
    return (values, flags, places, places.map { words[$0] })
  }

  static func reply(toHelpOrUnknown words: [String]) -> ControlReply? {
    let row = row(of: words)
    let command = row.map(verbs) ?? Array(words.prefix(1))
    let options = options(of: words)
    let isOpen = [
      ["php", "ini"], ["site", "commands"], ["site", "name"], ["site", "env"], ["site", "new"],
    ].contains(command)
    let ownText =
      command == ["site", "commands"] && words.dropFirst(3).first == "add" ? 6 : words.count
    var room = isOpen ? .max : (row ?? "").replacing(option, with: "").split(separator: " ").count
    var (problem, rest) = (String?.none, words.prefix(ownText))
    while let word = rest.popFirst() {
      if ["--help", "-h"].contains(word) {
        let lines = lines(of: command)
        return lines.isEmpty ? unknown(words) : ControlReply(text: lines)
      }
      if let takesValue = options[word] {
        if takesValue, rest.popFirst() == nil { problem = problem ?? "\(word) needs a value." }
      } else if word.isLikeAnOption, command != ["site", "new"] {
        problem = problem ?? "\(command.joined(separator: " ")) does not know \(word)."
      } else if room == 0 {
        problem = problem ?? "\(command.joined(separator: " ")) does not take \(word)."
      } else {
        room -= 1
      }
    }
    guard let row else { return words.isEmpty || words == ["db"] ? nil : unknown(words) }
    return problem.map {
      ControlReply(
        status: 64,
        text: "\($0) It is: \(Caller.isAgent ? form(command.joined(separator: " ")) : row)")
    }
  }

  func answer(_ request: ControlRequest) async -> ControlReply {
    if request.cancels == true {
      openCalls[request.call ?? ""]?.cancel()
      return ControlReply(text: "")
    }
    let call = OpenCall()
    if let id = request.call { openCalls[id] = call }
    defer { if let id = request.call { openCalls[id] = nil } }
    var reply = await Caller.$isAgent.withValue(request.isAgent) {
      await Caller.$call.withValue(call) {
        await Wording.$isPlain.withValue(true) { await answerPlainly(request) }
      }
    }
    let keepsColors = !request.isAgent && request.arguments.first == "logs"
    reply.text = keepsColors ? reply.text.harmlessInColor : reply.text.harmless
    reply.note = reply.note?.harmless
    return reply
  }

  static func row(_ fields: [String]) -> String {
    fields.map { $0.isEmpty ? "-" : $0.onOneLine }.joined(separator: "\t")
  }

  static func form(_ command: String) -> String {
    if Caller.isAgent, let tool = MCP.tools.first(where: { $0.commands.contains(command) }) {
      return "\(tool.name) takes \(tool.properties.map(\.name).joined(separator: ", "))"
    }
    return usage.first { verbs(of: $0.words).joined(separator: " ") == command }?.words ?? command
  }

  nonisolated static func command(_ tool: String, _ arguments: [String: String]) -> String {
    let words = MCP.tools.first { $0.name == tool }?.words(arguments) ?? []
    let quoted = words.map {
      $0.wholeMatch(of: /<[a-z ]+>|[A-Za-z0-9_.,:=@%+\/-]+/) == nil ? "\"\($0)\"" : $0
    }
    return ([appName.lowercased()] + quoted).joined(separator: " ")
  }

  nonisolated static func way(_ tool: String, _ arguments: [String: String]) -> String {
    guard Caller.isAgent else { return command(tool, arguments) }
    let given = arguments.sorted { $0.key < $1.key }.map { "\"\($0.key)\": \"\($0.value)\"" }
    return "\(tool) {\(given.joined(separator: ", "))}"
  }

  func way(_ tool: String, _ arguments: [String: String]) -> String { Self.way(tool, arguments) }

  static func list(_ names: [String]) -> String {
    names.isEmpty ? "none" : names.joined(separator: ", ")
  }

  func phpLine(_ word: String?) -> String? {
    guard let word = word?.lowercased() else { return nil }
    let number = word.hasPrefix("php-") ? String(word.dropFirst(4)) : word
    return phpLines.first { $0 == number || phpVersions[$0] == number }
  }

  func noSuchPHP(_ word: String?) -> ControlReply {
    guard let word, !phpLines.isEmpty else {
      return ControlReply(
        status: 1, text: "PHP is not installed. First: \(way("install", ["name": "php"]))")
    }
    let offered = offers.first {
      $0.kind == .php
        && [$0.kind.line(ofVersion: $0.entry.version), $0.entry.version].contains(word)
    }
    let next = offered.map {
      ". Next: "
        + way("install", ["name": "php", "line": $0.kind.line(ofVersion: $0.entry.version)])
    }
    return ControlReply(
      status: 1,
      text: "PHP \(word) is not installed. Here: \(Self.list(phpLines))\(next ?? "")")
  }

  private func answerPlainly(_ request: ControlRequest) async -> ControlReply {
    var words = request.arguments
    let verb = words.first ?? "status"
    if request.isAgent, let refusal = refusal(verb, Array(words.dropFirst())) {
      return ControlReply(status: 77, text: refusal)
    }
    if let reply = Self.reply(toHelpOrUnknown: words) { return reply }
    if let at = Self.parts(of: words).flags["--json"] {
      words.remove(at: at)
      let reply = await self.reply(to: words, request, asJSON: true)
      return reply.status == 0 ? reply.json.map { ControlReply(text: $0) } ?? reply : reply
    }
    return await reply(to: words, request, asJSON: false)
  }

  private func reply(
    to words: [String], _ request: ControlRequest, asJSON: Bool
  ) async -> ControlReply {
    let verb = words.first ?? "status"
    var words = words
    if let at = Self.placeOfSite(in: words), at < words.count, services(named: words[at]).isEmpty {
      if site(named: words[at]) == nil, let found = branch(named: words[at], from: request.folder) {
        return words.starts(with: ["site", "info"])
          ? branchInfo(found) : hasNoSettings(found)
      }
      let found = sites(named: words[at], from: request.folder)
      if found.count > 1 {
        return ControlReply(
          status: 1,
          text: "\(found.count) sites serve \(found[0].folder.path). Say which: "
            + found.map(\.name).joined(separator: ", "))
      }
      if let site = found.first { words[at] = site.address }
    }
    words = Array(words.dropFirst())
    let rest = Array(words.dropFirst())
    switch (verb, words.first) {
    case ("status", nil):
      let isEmpty = Caller.isAgent && sites.isEmpty && services.isEmpty
      return ControlReply(
        text: isEmpty
          ? "No site and no service is here yet. First: \(way("install", ["name": "httpd"])), "
            + "then site_add for a folder." : statusText,
        json: Self.json(statusObject))
    case ("features", _): return await features(words.first)
    case ("check", _):
      await checkSetup()
      return ControlReply(
        status: setupChecks.contains(where: \.needsAttention) ? 1 : 0,
        text: setupChecks.map {
          "\($0.passed ? "ok  " : $0.isOptional ? "off " : "FAIL") \($0.title): \($0.state)\n"
            + "     \($0.detail)"
        }.joined(separator: "\n"))
    case ("skill", _): return ControlReply(text: skillFolder.path)
    case ("connect", _): return await connect(words.first)
    case ("site", "info"): return siteInfo(rest.first)
    case ("site", "clone"): return await cloneSite(rest, isAgent: request.isAgent)
    case ("site", "queries"): return await siteQueries(rest)
    case ("site", "type"), ("site", "web-root"), ("site", "addresses"):
      return await siteSetting(words[0], rest)
    case ("site", "note"): return siteNote(rest)
    case ("site", "check"): return await siteCheck(rest)
    case ("site", "commands"): return await siteCommands(rest, isAgent: request.isAgent)
    case ("php", "ext"): return await phpExtensions(rest)
    case ("php", "ini"): return await phpSettings(rest, isAgent: request.isAgent)
    case ("php", "limits"): return await phpLimits(rest)
    case ("set", _): return await serviceSettings(words)
    case ("updates", _): return updatesReply
    case ("start", _), ("stop", _), ("restart", _): return await run(verb, words)
    case ("site", "add"): return await addSite(rest, from: request.folder, isAgent: request.isAgent)
    case ("site", "new"): return await newSite(rest, isAgent: request.isAgent)
    case ("site", "remove"): return await withSite(rest.first) { await self.removeSite($0) }
    case ("site", "uses"): return await uses(rest)
    case ("site", "at-open"), ("site", "sleeps"), ("site", "port"):
      if rest.count == 1, let site = site(named: rest.first) {
        let word = words[0]
        return ControlReply(
          text: word == "port"
            ? site.proxy.map(String.init) ?? "none"
            : (word == "sleeps" ? site.sleeps : site.startsAtOpen) == true ? "on" : "off")
      }
      return await setSite(words[0], rest)
    case ("site", "name"):
      let title = rest.dropFirst().joined(separator: " ")
      if title.isEmpty, let site = site(named: rest.first) {
        return ControlReply(text: site.title ?? site.name)
      }
      return await withSite(rest.first) { site in
        await self.change(site.name) { $0.title = title }
      }
    case ("site", "env"): return await values(rest)
    case ("site", "write-env"): return await writeEnv(rest, isAgent: request.isAgent)
    case ("connections", _): return await connections(words)
    case ("site", "setup"):
      guard let site = site(named: rest.first) else { return noSuchSite() }
      if request.isAgent {
        let steps = setupSteps(for: site).filter(\.isOn).map(\.command).joined(separator: "\n")
        if let refusal = await refusal(toChange: site.label, "\(site.folder.path)\n\(steps)") {
          return refusal
        }
      }
      let done = await setUp(site, setupSteps(for: site).filter(\.isOn))
      return ControlReply(
        status: done.isDone ? 0 : 1,
        text: done.lines.isEmpty ? "Nothing to set up." : done.lines.joined(separator: "\n"))
    case ("remove", _): return await removeProgram(words)
    case ("open", _):
      if let site = site(named: words.first), status(of: site).level != .running {
        let started = await run("start", [site.address])
        guard started.status == 0 else { return started }
      }
      return await withSite(words.first) { await self.open($0) }
    case ("db", "backups"): return databaseBackups(rest)
    case ("db", _): return await database(words.first ?? "list", rest)
    case ("logs", _):
      return await logs(words, isAgent: request.isAgent, readsHere: request.isAgent || asJSON)
    case ("mail", "list"), ("mail", "show"): return await caughtMail(words[0], rest)
    case ("mail", _):
      return await openMail()
        ? ControlReply(text: "Opened.") : ControlReply(status: 1, text: "Mailpit is not running.")
    case ("install", _): return await install(words, askingFirst: request.isAgent)
    case ("update", _): return await update(words.first?.lowercased(), line: rest.first)
    case ("use", "php"): return await usePHP(rest, in: request.folder)
    case ("use", "apache"), ("use", "nginx"):
      return await useServer(words[0], for: rest.first, in: request.folder)
    case ("quit", _):
      quitsByCommand = true
      NSApp.perform(#selector(NSApplication.terminate(_:)), with: nil, afterDelay: 0.1)
      return ControlReply(text: "Quitting.")
    default: return Self.unknown(request.arguments)
    }
  }

  private func setSite(_ word: String, _ rest: [String]) async -> ControlReply {
    let entry = rest.dropFirst().first ?? ""
    if word == "port" {
      guard entry == "none" || Int(entry).map((1...65535).contains) == true else {
        return ControlReply(
          status: 64, text: "Say a port from 1 to 65535, or none: \(Self.form("site port"))")
      }
      if let site = site(named: rest.first), let port = Int(entry), site.proxy != port,
        let holder = holder(ofPort: port)
      {
        return ControlReply(
          status: 1,
          text: "Port \(port) belongs to \(holder), so \(site.address) would not reach a server of "
            + "its own there. Free here: \(nextAppPort())")
      }
      return await withSite(rest.first) { site in
        await self.change(site.name) { $0.setServerPort(Int(entry)) }
      }
    }
    guard let isOn = ["on": true, "off": false][entry] else {
      return ControlReply(status: 64, text: "Say on or off: \(Self.form("site \(word)"))")
    }
    return await withSite(rest.first) { site in
      await self.change(site.name) {
        if word == "sleeps" {
          $0.sleeps = isOn ? true : nil
        } else {
          $0.startsAtOpen = isOn
        }
      }
    }
  }

  // note: an agent reads freely once agents are let in; what it changes has a switch of its
  // own in Settings, and what removes, opens a window or reaches other devices is the person's.
  private func refusal(_ verb: String, _ words: [String]) -> String? {
    let place = "\(appName)'s Settings, Terminal & Agents"
    guard agentSetting("agentsAllowed", default: false) else {
      return "AI agents are switched off in \(place)."
    }
    let reads: Bool
    switch (verb, words.first) {
    case ("site", "uses"), ("site", "env"), ("site", "commands"), ("site", "name"),
      ("site", "at-open"), ("site", "sleeps"), ("site", "port"), ("site", "type"),
      ("site", "web-root"), ("site", "addresses"), ("site", "queries"), ("php", "limits"):
      reads = words.count < 3
    case ("php", "ext"): reads = !["on", "off"].contains(words.dropFirst().first ?? "")
    case ("php", "ini"): reads = words.count < 4
    case ("set", _): reads = words.count < 3
    case ("site", "check"): reads = !words.contains { ["--ignore", "--heed"].contains($0) }
    default: reads = false
    }
    switch (verb, words.first) {
    case ("status", _), ("logs", _), ("db", "list"), ("features", _), ("check", _), ("skill", _),
      ("site", "info"), ("install", nil), ("connections", _),
      ("db", "backups"), ("mail", "list"), ("mail", "show"), ("updates", _):
      return nil
    case _ where reads: return nil
    case ("site", "uses"), ("site", "env"), ("site", "commands"), ("site", "name"),
      ("site", "at-open"), ("site", "sleeps"), ("site", "port"), ("site", "setup"),
      ("site", "type"), ("site", "web-root"), ("site", "addresses"), ("site", "queries"),
      ("site", "write-env"), ("site", "check"), ("php", "ext"), ("php", "ini"), ("php", "limits"),
      ("set", _),
      ("use", _):
      return agentSetting("agentsMayChange", default: true)
        ? nil : "Changing settings is switched off for agents in \(place)."
    case ("start", _), ("stop", _), ("restart", _):
      return agentSetting("agentsMayRun", default: true)
        ? nil : "Starting and stopping is switched off for agents in \(place)."
    case ("site", "add"), ("site", "new"), ("site", "clone"), ("db", "create"), ("db", "backup"):
      guard agentSetting("agentsMayCreate", default: true) else {
        return "Creating sites and databases is switched off for agents in \(place)."
      }
      return verb == "db" || webService?.isRunning == true
        || agentSetting("agentsMayRun", default: true)
        ? nil
        : "The web server is stopped, and starting is switched off for agents in \(place)."
    case ("install", _):
      return agentSetting("agentsMayInstall", default: false)
        ? nil : "Installing is switched off for agents in \(place)."
    default: return "Only the person at this Mac can do that, in \(appName)'s window."
    }
  }

  static func ask(_ question: String, _ detail: String, _ yes: String) async -> Bool {
    let no = Wording.$isPlain.withValue(false) {
      yes == localized("Install") ? localized("Don't Install") : localized("Don't Allow")
    }
    let open = OpenQuestion(question, detail, yes: yes, no: no)
    return await withTaskCancellationHandler {
      await open.answer()
    } onCancel: {
      Task { @MainActor in open.end(false) }
    }
  }

  var agentConnections: [AgentConnection] {
    AgentConnection.found(home: agentHome, programFolders: agentProgramFolders)
  }

  func isConnected(_ agent: AgentConnection) async -> Bool {
    let name = appName.lowercased()
    return await Task.detached { agent.isConnected(name) }.value
  }

  func setConnected(_ isOn: Bool, _ agent: AgentConnection) async -> String? {
    let (name, command) = (appName.lowercased(), ownCommand.path)
    let (skill, skills) = (skillFolder, skillsFolder)
    return await Task.detached {
      do {
        try isOn ? agent.connect(name, to: command) : agent.disconnect(name)
        if isOn { try agent.link(skill, of: skills) } else { agent.unlink(from: skills) }
        return nil
      } catch {
        return error.localizedDescription
      }
    }.value
  }

  private var statusText: String {
    let siteLines = sites.flatMap { site in
      let status = statusNow(of: site).text
      return ([site] + branches(of: site)).map {
        Self.row([
          $0.name == site.name ? "site" : "branch", $0.name,
          address(of: $0)?.absoluteString ?? $0.address, $0.folder.path,
          site.php.map { "PHP \($0)" } ?? "-", status,
        ])
      }
    }
    let serviceLines = services.map {
      Self.row(["service", $0.id, $0.title, "127.0.0.1:\($0.port)", $0.status])
    }
    return (siteLines + serviceLines).joined(separator: "\n")
  }

  static func json(_ object: [String: Any]) -> String {
    let data = try? JSONSerialization.data(
      withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    return data.map { String(decoding: $0, as: UTF8.self).withControlsEscaped } ?? "{}"
  }

  func object(of site: Site) -> [String: Any] {
    let status = statusNow(of: site)
    var row: [String: Any] = [
      "name": site.name, "title": site.label, "names": site.names,
      "address": address(of: site)?.absoluteString ?? site.address, "folder": site.folder.path,
      "type": Self.type(of: site), "php": site.php ?? "",
      "webServer": site.proxy != nil ? "own" : site.usesNginx ? "nginx" : "apache",
      "status": status.text, "running": status.level == .running,
      "startsAtOpen": site.startsAtOpen == true, "sleeps": site.sleeps == true,
      "shared": site.isShared, "publicLink": publicLinks[site.name] != nil,
      "connection": way("connections", ["name": site.name]),
      "uses": uses(of: site).map { use in
        var row: [String: Any] = ["id": use.id, "running": use.service?.isRunning == true]
        row["title"] = use.service?.title
        return row
      },
      "commands": (site.commands ?? []).map {
        [
          "name": $0.name, "command": $0.command, "on": $0.isOn,
          "status": self.status(of: $0, in: site),
        ] as [String: Any]
      },
      "branches": branches(of: site).map {
        ["address": address(of: $0)?.absoluteString ?? $0.address, "folder": $0.folder.path]
      },
    ]
    (row["webRoot"], row["port"]) = (site.webRoot, site.proxy)
    row["database"] = site.database.map { ["name": $0.name, "server": $0.server] }
    return row
  }

  var installedLanguages: [[String: String]] {
    nodeVersions.map { ["name": "node", "version": $0] }
      + runtimeVersions.map { ["name": $0.kind.id, "version": $0.version] }
  }

  // note: what takes long and is under way: programs that are being installed, with their bytes
  // while they are downloaded, and the step of a site that is being made.
  private var work: [[String: Any]] {
    installing.sorted().map { id in
      var row: [String: Any] = [
        "what": "Installing \(listed.first { $0.id == id }?.title ?? id)"
      ]
      if let bytes = downloads[id] {
        (row["receivedBytes"], row["totalBytes"]) = (bytes.received, bytes.of)
      }
      return row
    } + (siteWork.map { [["what": $0]] } ?? [])
  }

  private var statusObject: [String: Any] {
    let serviceRows = services.map { service in
      var row: [String: Any] = [
        "id": service.id, "title": service.title, "version": service.version,
        "host": "127.0.0.1", "port": service.port, "status": service.status,
        "running": service.isRunning,
      ]
      if hasConnection(service) {
        row["connection"] = way("connections", ["name": service.id])
      }
      if let user = service.kind.user { (row["user"], row["password"]) = (user, "") }
      if service.kind == .mailpit { row["page"] = mailPage(of: service) }
      return row
    }
    return [
      "sites": sites.map(object), "services": serviceRows, "work": work,
      "php": phpLines.map { ["line": $0, "version": phpVersions[$0] ?? $0] },
      "languages": installedLanguages,
    ]
  }

  func siteName(_ entry: String?) -> String? {
    entry.map { $0.hasSuffix(".local") ? String($0.dropLast(6)) : $0 }
  }

  func site(named entry: String?) -> Site? {
    let wanted = siteName(entry)
    return sites.first { $0.name == wanted }
  }

  // note: these commands name a site at the place given here; what is given there becomes the
  // site's address before the command is read.
  private static func placeOfSite(in words: [String]) -> Int? {
    switch (words.first, words.dropFirst().first) {
    case ("site", "add"), ("site", "new"), ("site", "clone"): nil
    case ("site", _): 2
    case ("connections", _) where words.count > 2 && words[2].contains(/[.\/]/): 2
    case ("open", _), ("start", _), ("stop", _), ("restart", _), ("connections", _): 1
    case ("logs", _): parts(of: words).places.dropFirst().first
    default: nil
    }
  }

  // note: a site is named by its name, by one of its addresses or by a folder, its own or one
  // inside it. A word alone is a folder only when a site serves that very folder: a mistyped
  // name does not reach the site of the project the person stands in.
  private func sites(named entry: String, from folder: String) -> [Site] {
    let (called, address) = (entry.lowercased(), Self.host(in: entry))
    if let site = sites.first(where: {
      $0.name == called || address.map($0.names.contains) == true
    }) {
      return [site]
    }
    guard let (place, isPath) = Self.place(named: entry, from: folder) else { return [] }
    return sites(at: place.path).filter {
      isPath || $0.folder.resolvingSymlinksInPath().path == place.resolvingSymlinksInPath().path
    }
  }

  static func host(in entry: String) -> String? {
    entry.lowercased().wholeMatch(of: /(?:https?:\/\/)?([^\/:]+)(?:[:\/].*)?/).map { String($0.1) }
  }

  static func place(named entry: String, from folder: String) -> (folder: URL, isPath: Bool)? {
    let place = URL(
      filePath: (entry as NSString).expandingTildeInPath, directoryHint: .isDirectory,
      relativeTo: URL(filePath: folder, directoryHint: .isDirectory)
    ).standardizedFileURL
    guard !entry.isEmpty, FileManager.default.fileExists(atPath: place.path) else { return nil }
    return (place, entry.contains("/") || entry.hasPrefix(".") || entry.hasPrefix("~"))
  }

  private func sites(at folder: String) -> [Site] {
    let path = { (folder: URL) in folder.resolvingSymlinksInPath().path + "/" }
    let holding = sites.filter { path(URL(filePath: folder)).hasPrefix(path($0.folder)) }
    let deepest = holding.map { path($0.folder).count }.max()
    return holding.filter { path($0.folder).count == deepest }
  }

  func services(named name: String?) -> [ServiceModel] {
    guard let wanted = name?.lowercased() else { return [] }
    if wanted == "all" { return services }
    return services.filter {
      [$0.id, $0.kind.id, $0.kind.name.lowercased(), $0.title.lowercased()].contains(wanted)
    }
  }

  // note: a stop that is asked while an earlier start still waits for its server ends that
  // wait, and the start says so: what it started is stopped in the next turn.
  private func run(_ verb: String, _ words: [String]) async -> ControlReply {
    let earlier = lastServiceCommand
    let name = words.first ?? ""
    let ids =
      (name.lowercased() == "all" ? sites : [site(named: name)].compactMap(\.self)).map(\.name)
      + services(named: name).map(\.id)
    if verb == "stop" { stopsAsked.formUnion(ids) }
    let turn = Task {
      _ = await earlier?.value
      if verb == "stop" { stopsAsked.subtract(ids) }
      let reply = await runInTurn(verb, words)
      let isStopped = verb != "stop" && !stopsAsked.isDisjoint(with: ids)
      return isStopped
        ? ControlReply(status: 1, text: "\(name): a stop was asked while it started, so it stops.")
        : reply
    }
    lastServiceCommand = turn
    return await turn.value
  }

  private func runInTurn(_ verb: String, _ words: [String]) async -> ControlReply {
    guard let name = words.first else {
      return ControlReply(status: 64, text: "Name a service or a site: \(Self.form(verb))")
    }
    let chosen = services(named: name)
    if verb != "stop" { applyEditedPHPSettings() }
    if name.lowercased() == "all" {
      startedSites = verb == "stop" ? [] : Set(sites.map(\.name))
      heldSites = verb == "stop" ? Set(sites.filter { $0.sleeps == true }.map(\.name)) : []
      await web?.hold(heldSites)
      await web?.start(onlySitesNamed: startedSites)
    }
    guard !chosen.isEmpty else {
      guard name.lowercased() != "all" else {
        return ControlReply(text: "No service is installed: nothing to \(verb).")
      }
      guard let site = site(named: name) else {
        return ControlReply(
          status: 1,
          text: "No such service or site. Installed: "
            + Self.list(services.map(\.id) + sites.map(\.name)))
      }
      if verb != "start" { await stop(site) }
      if verb != "stop" { await start(site) }
      let status = verb == "stop" ? status(of: site) : await settledStatus(of: site)
      let failed = verb == "stop" ? startedSites.contains(site.name) : status.level != .running
      return ControlReply(
        status: failed ? 1 : 0,
        text: (["\(site.address): \(status.text)"]
          + uses(of: site).compactMap(\.service).map { "\($0.title): \($0.status)" }
          + (failed ? await reasons(for: site) : [])).joined(separator: "\n"))
    }
    for service in chosen {
      while service.isChanging { try? await Task.sleep(for: .milliseconds(50)) }
      if verb != "start" { await service.stop() }
      if verb != "stop", !service.isRunning { await service.toggle() }
    }
    guard verb == "stop" else { return await outcome(of: chosen) }
    return ControlReply(
      status: chosen.contains(where: \.isRunning) ? 1 : 0,
      text: chosen.map { "\($0.title): \($0.isRunning ? $0.status : "Stopped")" }
        .joined(separator: "\n"))
  }

  // note: a command that ends within a second of its start is told as a failed start.
  func settledStatus(of site: Site) async -> SiteStatus {
    let waits = { !self.stopsAsked.contains(site.name) }
    for _ in 0..<200 where waits() && status(of: site).level == .starting {
      try? await Task.sleep(for: .milliseconds(100))
    }
    for _ in 0..<10
    where waits() && (site.commands ?? []).contains(where: \.isOn)
      && status(of: site).level == .running
    {
      try? await Task.sleep(for: .milliseconds(100))
    }
    return statusNow(of: site)
  }

  // note: whether the site's own server listens is asked only where a command answers; the
  // window draws the state many times a second.
  func statusNow(of site: Site) -> SiteStatus {
    let status = status(of: site)
    guard status.level == .running, let port = site.proxy, !somethingListens(on: port) else {
      return status
    }
    return SiteStatus(
      level: .attention, text: "Does not answer: nothing listens on its port \(port)")
  }

  func outcome(of chosen: [ServiceModel]) async -> ControlReply {
    for _ in 0..<200 where chosen.contains(where: { $0.status == "Starting…" }) {
      try? await Task.sleep(for: .milliseconds(100))
    }
    let failed = chosen.filter(\.needsAttention)
    var lines = chosen.map { "\($0.title): \($0.status)" }
    for service in failed { lines += await reasons(for: service) }
    return ControlReply(status: failed.isEmpty ? 0 : 1, text: lines.joined(separator: "\n"))
  }

  // note: lsof names the programs of this Mac's user only; the port of another user's program
  // is told without a name.
  private func reasons(for service: ServiceModel) async -> [String] {
    let start = way("start", ["name": service.id])
    guard let taken = service.takenPort else {
      return lastLines(of: service.log) + ["Next: \(way("logs", ["name": service.id]))"]
    }
    let free = freePort(for: service, insteadOf: taken)
    if let own = holder(ofPort: taken, wantedBy: service) {
      return [
        "Port \(taken) is held by \(own.title), a service of \(appName).",
        "Next: \(way("stop", ["name": own.id])), then \(start); or the person clicks "
          + "Use Port \(free) on the page of \(service.title), and both run.",
      ]
    }
    let found = await Task.detached {
      try? Tool.run(
        "/usr/sbin/lsof",
        ["-nP", "-w", "+c", "0", "-iTCP:\(taken)", "-sTCP:LISTEN", "-Fpc"])
    }.value
    let fields = (found ?? "").split(whereSeparator: \.isNewline)
    let value = { (field: Character) in fields.first { $0.first == field }?.dropFirst() }
    let holder = value("c").map { "\($0) (PID \(value("p") ?? "-"))" }
    return [
      "Port \(taken) is held by \(holder ?? "a program whose name is not readable here").",
      "Next: stop that program, then \(start); or the person clicks "
        + "Use Port \(free) on the page of \(service.title).",
    ]
  }

  private func lastLines(of log: URL) -> [String] {
    let lines = LogsView.tail(of: log, count: 10).lines.map { String($0.text.prefix(500)) }
    return lines.isEmpty ? ["\(log.path) is empty."] : ["The end of \(log.path):"] + lines
  }

  func reasons(for site: Site) async -> [String] {
    guard let webService else { return ["Next: \(way("install", ["name": "httpd"]))"] }
    if let problem = site.problem { return [problem] }
    var lines: [String] = []
    for use in uses(of: site) where use.service == nil {
      lines.append("Next: \(way("install", Self.program(use.id)))")
    }
    if let line = site.php, !phpLines.contains(line) {
      lines.append("Next: \(way("install", ["name": "php", "line": line]))")
    }
    let nginx = site.usesNginx ? services.filter { $0.kind == .nginx } : []
    for part in [webService] + nginx + uses(of: site).compactMap(\.service)
    where part.needsAttention {
      lines += await reasons(for: part)
    }
    let commands = (site.commands ?? []).filter(\.isOn)
    let isSilent =
      startedSites.contains(site.name) && site.proxy.map { !somethingListens(on: $0) } == true
    for command in commands {
      let id = WebServer.commandID(site, command)
      if case .exited? = commandStates[id] {} else if !isSilent { continue }
      lines += lastLines(of: logFolder.appending(path: "\(id).log"))
    }
    if isSilent, commands.isEmpty {
      lines.append(
        "Next: start the site's server yourself, or let \(appName) run it: "
          + way(
            "site_commands",
            [
              "name": site.name, "action": "add", "command_name": "Server",
              "command": "<command>",
            ]))
    }
    return lines.contains { $0.hasPrefix("Next: ") }
      ? lines : lines + ["Next: \(way("logs", ["name": site.name]))"]
  }

  static func program(_ id: String) -> [String: String] {
    let parts = id.split(separator: "-", maxSplits: 1).map(String.init)
    return parts.count == 2 ? ["name": parts[0], "line": parts[1]] : ["name": id]
  }

  private func update(_ name: String?, line: String?) async -> ControlReply {
    let kinds = installedPrograms.map(\.kind)
    let kind = kinds.first { [$0.id, $0.name.lowercased()].contains(name) }
    guard name == nil || kind != nil else {
      return ControlReply(
        status: 1,
        text: "Not installed: \(name ?? ""). Installed: "
          + Self.list(Set(kinds.map(\.id)).sorted()))
    }
    let lines = installedPrograms.filter { $0.kind == kind }
      .map { $0.kind.line(ofVersion: $0.version) }
    if let line, let kind, !lines.contains(line) {
      return ControlReply(
        status: 1,
        text:
          "Not installed: \(kind.id) \(line). Installed: \(Self.list(lines.sorted().reversed()))")
    }
    installFailure = nil
    let updated = await installUpdates(of: kind?.id, line: line).map { "\($0.name) \($0.version)" }
    let told = updated + [installFailure].compactMap(\.self)
    return ControlReply(
      status: installFailure == nil ? 0 : 1,
      text: told.isEmpty ? "Nothing to update." : told.joined(separator: "\n"))
  }

  private func withSite(_ name: String?, _ action: (Site) async -> Void) async -> ControlReply {
    guard let site = site(named: name) else { return noSuchSite() }
    clearSiteFailure()
    await action(site)
    return ControlReply(status: siteFailure == nil ? 0 : 1, text: siteFailure ?? site.address)
  }

  private func uses(_ words: [String]) async -> ControlReply {
    guard let found = site(named: words.first) else { return noSuchSite() }
    if words.count > 1 {
      clearSiteFailure()
      let addable = servicesToAdd(to: found).map(\.id)
      let removable = uses(of: found).filter(\.canBeRemoved).map(\.id)
      if let id = words.dropFirst(2).first, words[1] == "add", addable.contains(id) {
        await addUse(id, to: found)
      } else if let id = words.dropFirst(2).first, words[1] == "remove", removable.contains(id) {
        await removeUse(id, of: found)
      } else {
        return ControlReply(
          status: 64,
          text: "\(Self.form("site uses")). To add: \(Self.list(addable)). "
            + "To remove: \(Self.list(removable)).")
      }
      if let siteFailure { return ControlReply(status: 1, text: siteFailure) }
    }
    let lines = uses(of: site(named: found.name) ?? found).map {
      "\($0.id)\t\($0.service?.status ?? "Not installed")\t\($0.reason)"
    }
    return ControlReply(
      text: lines.isEmpty ? "Nothing but the web server." : lines.joined(separator: "\n"))
  }

  func addSite(_ words: [String], from folder: String, isAgent: Bool) async -> ControlReply {
    guard let path = words.first else {
      return ControlReply(status: 64, text: "Name the folder: \(Self.form("site add"))")
    }
    let folder = URL(
      filePath: path, directoryHint: .isDirectory,
      relativeTo: URL(filePath: folder, directoryHint: .isDirectory)
    ).standardizedFileURL
    var site = suggestion(for: folder)
    if words.count > 1 { site.name = siteName(words[1]) ?? "" }
    guard webService != nil else { return noSuchSite() }
    let brought = (site.commands ?? []).map { "\($0.name)\n\($0.command)" }
    if isAgent, !brought.isEmpty, site.problem == nil,
      !sites.contains(where: { $0.name == site.name })
    {
      let exact = ([site.address] + brought + [folder.path]).joined(separator: "\n")
      if let refusal = await refusal(toChange: site.label, exact) { return refusal }
    }
    clearSiteFailure()
    guard await addSite(site) else {
      return ControlReply(status: 1, text: siteFailure ?? site.problem ?? "The site was not added.")
    }
    let setup = folder.appending(path: Self.setupFile)
    let isUnread =
      FileManager.default.fileExists(atPath: setup.path)
      && (try? JSONDecoder().decode(SiteSetup.self, from: Data(contentsOf: setup))) == nil
    let warning = siteFailure
    let saved = self.site(named: site.name) ?? site
    let status = await settledStatus(of: saved)
    let runs = status.level == .running
    let lines =
      [address(of: site)?.absoluteString ?? site.address] + (warning.map { [$0] } ?? [])
      + (isUnread ? ["\(Self.setupFile) could not be read: the site was added without it."] : [])
      + (runs
        ? []
        : ["The site is added, but it does not run: \(status.text)"] + (await reasons(for: saved)))
    return ControlReply(status: warning == nil && runs ? 0 : 1, text: lines.joined(separator: "\n"))
  }

  private func database(_ verb: String, _ words: [String]) async -> ControlReply {
    let servers = backedUpServers
    let running = servers.filter(\.isRunning)
    if verb == "list" {
      for server in running { await server.refreshDatabases() }
      let found = running.flatMap { server in server.databases.map { Self.row([server.id, $0]) } }
      let nothing =
        running.isEmpty
        ? "No database server runs. Installed: \(Self.list(servers.map(\.id)))"
        : "No database yet on \(Self.list(running.map(\.id)))"
      let stopped = servers.filter { !$0.isRunning }.map(\.id)
      let unseen =
        running.isEmpty || stopped.isEmpty
        ? [] : ["Stopped, so not asked: \(Self.list(stopped))"]
      let notes = (found.isEmpty ? [nothing] : []) + unseen
      return ControlReply(
        text: (found + (Caller.isAgent ? notes : [])).joined(separator: "\n"),
        json: Self.json([
          "databases": running.flatMap { server in
            server.databases.map { ["server": server.id, "name": $0] }
          }, "stopped": stopped,
        ]), note: notes.isEmpty ? nil : notes.joined(separator: "\n"))
    }
    guard let name = words.first, ["create", "backup"].contains(verb) else {
      return ControlReply(status: 64, text: "db list, db create <name> or db backup <name>")
    }
    let ids = { (servers: [ServiceModel]) in Self.list(servers.map(\.id)) }
    var holding = verb == "create" ? running.filter { $0.database?.isSQL == true } : running
    if words.count > 1 {
      holding = services(named: words[1]).filter { $0.database != nil }
      guard !holding.isEmpty else {
        return ControlReply(
          status: 1, text: "No such database server. Installed: \(ids(servers))")
      }
    } else if verb == "backup", !running.isEmpty {
      for server in running { await server.refreshDatabases() }
      holding = running.filter { $0.databases.contains(name) }
      guard !holding.isEmpty else {
        return ControlReply(status: 1, text: "No running server has a database named \(name).")
      }
    }
    guard let server = holding.first else {
      return ControlReply(
        status: 1,
        text: "No \(verb == "create" ? "SQL " : "")database server runs. Start one first. "
          + "Installed: \(ids(servers))")
    }
    guard holding.count == 1 else {
      return ControlReply(
        status: 1,
        text: "Name the server: "
          + way("database_\(verb)", ["name": name, "server": "<server>"])
          + ". Here: \(ids(holding))")
    }
    guard verb == "backup" || server.database?.isSQL == true else {
      return ControlReply(
        status: 1,
        text: "\(server.title) makes a database by itself at the first write into it: there is "
          + "nothing to create. Its address: "
          + way("connections", ["name": server.id, "database": name]))
    }
    guard server.isRunning else {
      return ControlReply(
        status: 1,
        text: "\(server.title) is stopped. First: \(way("start", ["name": server.id]))")
    }
    await server.refreshDatabases()
    if server.databaseFailure == nil, server.databases.contains(name) == (verb == "create") {
      return ControlReply(
        status: 1,
        text: verb == "create"
          ? "\(server.title) has a database \(name) already: nothing was changed."
          : "\(server.title) has no database \(name). Here: \(Self.list(server.databases))")
    }
    var text = "\(name) on \(server.title)"
    if verb == "create" {
      await server.createDatabase(name)
    } else {
      text = await server.backUp(name)?.path ?? text
    }
    guard let failure = server.databaseFailure else { return ControlReply(text: text) }
    let what = verb == "create" ? "was not created on" : "was not backed up from"
    return ControlReply(status: 1, text: "\(name) \(what) \(server.title): \(failure)")
  }

  private func logs(_ words: [String], isAgent: Bool, readsHere: Bool) async -> ControlReply {
    let parts = Self.parts(of: ["logs"] + words)
    let (lines, filter) = (parts.values["--lines"], parts.values["--filter"])
    let count = lines.map { Int($0) ?? 0 } ?? 50
    guard count > 0 else {
      return ControlReply(status: 64, text: "--lines is a whole number from 1.")
    }
    let name = parts.words.dropFirst().first
    let line = phpLine(name) ?? (name == "php" ? phpLines.first : nil)
    let files =
      site(named: name).map(logs(of:))
      ?? line.map { line in
        ["", "-fpm"].map { locations.logs.appending(path: "php-\(line)\($0).log") }
      } ?? services(named: name).map(\.log)
    guard !files.isEmpty else {
      return ControlReply(
        status: 1,
        text: "No such site, service or PHP version. Try: "
          + Self.list(sites.map(\.name) + services.map(\.id) + phpLines.map { "php-\($0)" }))
    }
    let paths = { (files: [URL]) in files.map(\.path).joined(separator: ", ") }
    let present = files.filter { FileManager.default.fileExists(atPath: $0.path) }
    let wantsMore = parts.flags["-f"] != nil
    guard !wantsMore || isAgent || !readsHere else {
      return ControlReply(status: 64, text: "-f keeps following a log: leave out --json.")
    }
    let follows = wantsMore && !present.isEmpty
    let written = present.filter {
      (try? FileManager.default.attributesOfItem(atPath: $0.path))?[.size] as? Int != 0
    }
    guard follows || !written.isEmpty else {
      return ControlReply(
        text: "The log is empty: \(paths(files))",
        json: Self.json([
          "files": files.map { ["path": $0.path, "lines": [String]()] }, "cut": false,
        ]))
    }
    let tail =
      ["/usr/bin/tail", "-n", String(count)] + (follows ? ["-f"] : [])
      + (follows ? present : written).map(\.path)
    guard readsHere || (filter != nil && !follows) else {
      return ControlReply(
        text: "", run: ["/bin/sh", "-c", Self.showsLog, "sh", filter ?? ""] + tail)
    }
    let most = isAgent ? (lines: 500, bytes: 60_000) : (lines: 10_000, bytes: 2_000_000)
    let found = await Task.detached {
      written.map {
        Self.end(
          of: $0, holding: filter, count: count, most: most.lines,
          bytes: most.bytes / written.count)
      }
    }.value
    let json = Self.json([
      "files": zip(written, found).map { ["path": $0.path, "lines": $1.lines] },
      "cut": found.contains(where: \.isCut),
    ])
    let told = zip(written, found).filter { !$1.lines.isEmpty }
      .map { "==> \($0.path) <==\n\($1.lines.joined(separator: "\n"))" }
    guard !told.isEmpty else {
      return ControlReply(
        text: "No line holds \"\(filter ?? "")\" in \(paths(written))", json: json)
    }
    let cut =
      found.contains(where: \.isCut)
      ? [
        "Cut: an answer holds at most \(most.lines) lines of a log, 2000 characters of a line and "
          + "\(most.bytes / 1000) KB. Narrow it with a filter."
      ] : []
    return ControlReply(text: (told + cut).joined(separator: "\n"), json: json)
  }

  // note: String.harmlessInColor for a log that Terminal follows, in the bytes of UTF-8, so a line
  // in another encoding stops nothing. Ctrl-C ends tail, and sed lives on to reset the color.
  private static let showsLog = #"""
    export LC_ALL=C; f=$1; shift
    c=$(printf '[\001-\010\013-\032\034-\037\177]|\302[\200-\237]|\330\234')
    c="$c|"$(printf '\342\200[\216\217\250-\256]|\342\201[\246-\251]')
    e=$(printf '\033') m=$(printf '\001') r=$(printf '\357\277\275')
    "$@" | /usr/bin/grep --line-buffered -a -i -F -e "$f" | (
      trap '' INT
      exec /usr/bin/sed -l -n -E -e "s/$(printf '\r')\$//" -e "s/$c/$r/g" \
        -e "s/$e(\[[0-9;]*m)/$m\1/g" -e "s/$e/$r/g" -e "s/$m/$e/g" -e p -e "/$e/h" \
        -e "\${x;/$e/s/.*/$e[0m/p;}"
    )
    """#

  // note: grep and tail read the file in pieces, so a log of any size is searched whole. The
  // case is ignored for English letters only.
  nonisolated private static func end(
    of log: URL, holding filter: String?, count: Int, most: Int, bytes: Int
  ) -> (lines: [String], isCut: Bool) {
    let tail = "/usr/bin/tail -n \"$2\""
    let read =
      filter == nil
      ? "\(tail) \"$1\"" : "/usr/bin/grep -a -i -F -e \"$3\" \"$1\" | \(tail)"
    let said = try? Tool.run(
      "/bin/sh",
      [
        "-c", "\(read) | /usr/bin/cut -b 1-2001", "sh", log.path,
        String(min(count, most + 1)), filter ?? "",
      ], environment: ["LC_ALL": "C"])
    let all = (said ?? "").split(separator: "\n", omittingEmptySubsequences: false).dropLast()
    var (kept, room, isCut) = ([String](), bytes, all.count > most)
    for line in all.suffix(most).reversed() {
      let isLong = line.utf8.count > 2000
      let text = isLong ? String(decoding: line.utf8.prefix(2000), as: UTF8.self) + "…" : "\(line)"
      room -= text.utf8.count + 1
      isCut = isCut || isLong || room < 0
      guard room >= 0 else { break }
      kept.append(text)
    }
    return (kept.reversed(), isCut)
  }

  private func install(_ words: [String], askingFirst: Bool) async -> ControlReply {
    let line = { (offer: ServiceOffer) in offer.kind.line(ofVersion: offer.entry.version) }
    let have = { (offer: ServiceOffer) in
      self.installedPrograms.first {
        $0.kind == offer.kind && $0.kind.isSameLine($0.version, offer.entry.version)
      }?.version
    }
    guard let wanted = words.first?.lowercased() else {
      return ControlReply(
        text: listed.isEmpty
          ? "There is no list of programs yet."
          : listed.map { offer in
            "\(offer.kind.id) \(line(offer))\t\(offer.entry.version)"
              + (have(offer).map { "\tinstalled: \($0)" } ?? "")
          }.joined(separator: "\n"))
    }
    let named = listed.filter { [$0.kind.id, $0.kind.name.lowercased()].contains(wanted) }
    guard let newest = named.first else {
      let names = Set(listed.map(\.kind.id)).sorted().joined(separator: ", ")
      return ControlReply(status: 1, text: "Not on the list. Offered: \(names)")
    }
    let kind = newest.kind
    let first = named.first(where: isFirstChoice) ?? newest
    let offer = words.dropFirst().first.map { wanted in
      named.first { [line($0), $0.entry.version].contains(wanted) }
    }
    guard let offer = offer ?? first else {
      return ControlReply(
        status: 1,
        text: "\(kind.name) \(words[1]) is not offered. "
          + "Its lines: \(named.map(line).joined(separator: ", ")).")
    }
    if let version = have(offer) {
      let others = named.filter { have($0) == nil }.map(line)
      let isOlder = update(for: kind, version: version) != nil
      let newer =
        Caller.isAgent
        ? "the person installs it, in the window of \(appName)"
        : "\(appName.lowercased()) update \(kind.id)"
      return ControlReply(
        text: "\(kind.name) \(version) is installed already."
          + (isOlder ? " Newer, \(offer.entry.version): \(newer)." : "")
          + (others.isEmpty ? "" : " Other lines offered: \(others.joined(separator: ", "))."))
    }
    if installing.contains(offer.id) {
      return ControlReply(
        status: 1,
        text: "\(kind.name) \(offer.entry.version) is being installed already. Ask again in a "
          + "moment: \(way("install", ["name": kind.id, "line": line(offer)]))")
    }
    if askingFirst, let refusal = await refusal(toInstall: offer) { return refusal }
    let newer =
      words.count > 1 || offer.id == newest.id
      ? ""
      : " A newer line is offered: \(way("install", ["name": kind.id, "line": line(newest)]))."
        + (extensionNote(of: newest).map { " \($0)" } ?? "")
    installFailure = nil
    await install(offer)
    return ControlReply(
      status: installFailure == nil ? 0 : 1,
      text: installFailure ?? "\(kind.name) \(offer.entry.version) is installed.\(newer)")
  }

  private func refusal(toInstall offer: ServiceOffer) async -> ControlReply? {
    let (question, detail, yes) = Wording.$isPlain.withValue(false) {
      (
        localized("An AI agent asks to install \(offer.title)"),
        localized(
          """
          \(offer.kind.name) \(offer.entry.version) comes from \(appName)'s list of programs. \
          You can switch off installs by agents in Settings, Terminal & Agents.
          """),
        localized("Install")
      )
    }
    return await refusal(question, detail, yes)
  }

  func refusal(ofNewFolder name: String) -> ControlReply? {
    if let problem = Site(name: name, folder: URL(filePath: "/")).problem {
      return ControlReply(status: 1, text: problem)
    }
    guard let projects = defaults.string(forKey: "projectsFolder"), !projects.isEmpty else {
      return ControlReply(
        status: 1, text: "Choose the projects folder first, in \(appName)'s Settings, General.")
    }
    let folder = URL(filePath: projects, directoryHint: .isDirectory).appending(path: name)
    guard !FileManager.default.fileExists(atPath: folder.path) else {
      return ControlReply(status: 1, text: "\(folder.path) already exists.")
    }
    return webService == nil ? noSuchSite() : nil
  }

  private func newSite(_ words: [String], isAgent: Bool) async -> ControlReply {
    let parts = Self.parts(of: ["site", "new"] + words)
    let servers = parts.words.filter { ["--apache", "--nginx"].contains($0) }
    let words = parts.words.dropFirst(2).filter { !servers.contains($0) }
    let (wanted, version, php) = (
      parts.values["--database"], parts.values["--version"], parts.values["--php"]
    )
    let template = SiteTemplate.allCases.first { $0.word == words.first }
    guard words.count == 2, servers.count < 2, let template else {
      return ControlReply(
        status: words.isEmpty ? 0 : 64,
        text: """
          site new <framework> <name> [--apache|--nginx] [--database <server|none>]
            [--version <version|kind>] [--php <line>]
          Frameworks: \(SiteTemplate.allCases.map(\.word).joined(separator: ", "))
          Without an option, the web server and the database of Settings, General, the newest
          version and the newest PHP. --version is for laravel and symfony, such as 12 or 7.4, and
          for vite the kind: \(SiteTemplate.vite.kinds.joined(separator: ", ")).
          """)
    }
    let name = words[1]
    if let refusal = refusal(ofNewFolder: name) { return refusal }
    let parent = URL(
      filePath: defaults.string(forKey: "projectsFolder") ?? "", directoryHint: .isDirectory)
    let kind = version.flatMap { version in
      template.kinds.first { $0.lowercased() == version.lowercased() }
    }
    let isVersion = template.package != nil && version?.wholeMatch(of: /\d+(\.\d+)*/) != nil
    guard version == nil || kind != nil || isVersion else {
      return ControlReply(
        status: 64,
        text: template.kinds.isEmpty
          ? template.package == nil
            ? "\(template.rawValue) is made in its newest version: leave out "
              + "\(Caller.isAgent ? "version" : "--version")."
            : "A version of \(template.rawValue) is a number, such as 12 or 7.4."
          : "\(template.rawValue) has these kinds: \(template.kinds.joined(separator: ", ")).")
    }
    guard php == nil || template.isPHP else {
      return ControlReply(
        status: 64,
        text: "\(template.rawValue) does not run on PHP: leave out "
          + "\(Caller.isAgent ? "php" : "--php").")
    }
    guard php == nil || phpLine(php) != nil else { return noSuchPHP(php) }
    guard servers.isEmpty || template.start == nil else {
      return ControlReply(
        status: 64,
        text: "\(template.rawValue) starts its own server: leave out "
          + "\(Caller.isAgent ? "web_server" : servers[0]).")
    }
    guard servers != ["--nginx"] || hasNginx else {
      return noNginx
    }
    let usesNginx =
      servers.first.map { $0 == "--nginx" }
      ?? (hasNginx && defaults.string(forKey: "newSiteServer") == "nginx")
    let fits = { (server: ServiceModel) in
      template.takesPostgreSQL ? server.kind == .postgresql : template.isPHP
    }
    var database = databaseServers.first {
      $0.id == defaults.string(forKey: "newSiteDatabase") && fits($0)
    }
    if let wanted {
      database = services(named: wanted).first { $0.database?.isSQL == true }
      guard wanted == "none" || database != nil else {
        return ControlReply(
          status: 1,
          text: "No such database server. Installed: "
            + Self.list(databaseServers.map(\.id)))
      }
      guard database.map(fits) != false else {
        return ControlReply(
          status: 64,
          text: template.takesPostgreSQL
            ? "\(template.rawValue) takes a PostgreSQL server, or none."
            : "\(template.rawValue) gets no database: leave out "
              + "\(Caller.isAgent ? "database" : "--database").")
      }
    }
    if isAgent {
      let place = "\(appName)'s Settings, Terminal & Agents"
      if let database, !database.isRunning, !agentSetting("agentsMayRun", default: true) {
        return ControlReply(
          status: 77,
          text: "\(database.title) is stopped, and starting is switched off for agents in "
            + "\(place).")
      }
      let offers = needs(of: template).offers
      guard offers.isEmpty || agentSetting("agentsMayInstall", default: false) else {
        return ControlReply(
          status: 77,
          text: "\(template.rawValue) needs \(offers.map(\.title).formatted()), and installing "
            + "is switched off for agents in \(place).")
      }
      for offer in offers {
        if let refusal = await refusal(toInstall: offer) { return refusal }
      }
    }
    clearSiteFailure()
    let isMade = await createSite(
      named: name, from: .template(template, version: kind ?? version), in: parent,
      php: phpLine(php),
      server: usesNginx ? "nginx" : nil, newDatabaseOn: database)
    guard isMade, let site = sites.first(where: { $0.name == name }) else {
      return ControlReply(status: 1, text: siteFailure ?? "The site was not made.")
    }
    let warning = siteFailure
    let status = await settledStatus(of: site)
    let runs = status.level == .running
    let lines =
      [address(of: site)?.absoluteString ?? site.address, site.folder.path]
      + (warning.map { [$0] } ?? [])
      + (runs
        ? []
        : ["The project is made, but its site does not run: \(status.text)"]
          + (await reasons(for: site)))
    return ControlReply(status: warning == nil && runs ? 0 : 1, text: lines.joined(separator: "\n"))
  }

  private func values(_ words: [String]) async -> ControlReply {
    let pairs = words.dropFirst().map { $0.split(separator: "=", maxSplits: 1).map(String.init) }
    let isKey = { (key: String) in key.wholeMatch(of: /[A-Za-z_][A-Za-z0-9_]*/) != nil }
    let areValues = words.dropFirst().allSatisfy { $0.contains("=") }
    guard areValues, pairs.allSatisfy({ $0.first.map(isKey) == true }) else {
      return ControlReply(
        status: 64, text: "\(Self.form("site env")). A value is KEY=VALUE; KEY= removes it.")
    }
    let reply = await withSite(words.first) { site in
      guard !pairs.isEmpty else { return }
      await self.change(site.name) { site in
        var values = site.environment ?? [:]
        for pair in pairs { values[pair[0]] = pair.count > 1 ? pair[1] : nil }
        site.environment = values.isEmpty ? nil : values
      }
    }
    guard reply.status == 0, let site = site(named: words.first) else { return reply }
    let lines = (site.environment ?? [:]).sorted { $0.key < $1.key }
      .map { "\($0.key)=\($0.value)" }
    return ControlReply(text: lines.isEmpty ? "No values." : lines.joined(separator: "\n"))
  }

  private func removeProgram(_ words: [String]) async -> ControlReply {
    let tools = Self.webTools.compactMap { kind in
      toolPrograms[kind.id].map { (kind, $0.version) }
    }
    let installed =
      services.map { ($0.kind, $0.version) } + phpVersions.values.map { (ServiceKind.php, $0) }
      + nodeVersions.map { (ServiceKind.node, $0) } + runtimeVersions.map { ($0.kind, $0.version) }
      + tools
    let wanted = words.first?.lowercased()
    let found = installed.filter { kind, version in
      [kind.id, kind.name.lowercased()].contains(wanted)
        && (words.count < 2 || kind.line(ofVersion: version) == words[1])
    }
    guard found.count == 1, let (kind, version) = found.first else {
      let names = (found.isEmpty ? installed : found).map {
        "\($0.0.id) \($0.0.line(ofVersion: $0.1))"
      }
      return ControlReply(
        status: 1,
        text: "\(found.isEmpty ? "Not installed" : "Say which line"). Installed: "
          + Self.list(names))
    }
    let users = users(of: kind, version: version).joined(separator: ", ")
    guard users.isEmpty || (kind != .php && canRemove(kind, version: version)) else {
      let advice =
        kind != .php
        ? ""
        : " Give each another version first, \(appName.lowercased()) use php <line> --site <site>, "
          + "or remove it on its page in the window."
      return ControlReply(
        status: 1, text: "\(kind.name) \(version) is used by: \(users).\(advice)")
    }
    await remove(kind, version: version)
    return ControlReply(
      text: "\(kind.name) \(version) is removed. Its data stays."
        + (users.isEmpty ? "" : " Now without their database server: \(users)."))
  }

  private var noNginx: ControlReply {
    ControlReply(
      status: 1, text: "nginx is not installed. First: \(way("install", ["name": "nginx"]))")
  }

  private func useServer(_ server: String, for name: String?, in folder: String) async
    -> ControlReply
  {
    if let found = branch(named: name ?? ".", from: folder) { return hasNoSettings(found) }
    let chosen = name.map { sites(named: $0, from: folder) } ?? sites(at: folder)
    guard !chosen.isEmpty else { return noSuchSite() }
    guard server == "apache" || hasNginx else {
      return noNginx
    }
    guard chosen.allSatisfy({ $0.proxy == nil }) else {
      return ControlReply(status: 1, text: "A site with its own server has no web server choice.")
    }
    clearSiteFailure()
    for site in chosen {
      await change(site.name) { $0.server = server == "nginx" ? "nginx" : nil }
    }
    let served = sites.filter { site in chosen.contains { $0.name == site.name } }
    let problems = served.compactMap { site in site.problem.map { "\(site.address): \($0)" } }
    let unread = { (site: Site) in
      server == "nginx"
        && FileManager.default.fileExists(
          atPath: site.documentRoot.appending(path: ".htaccess").path)
        ? " (nginx does not read its .htaccess)" : ""
    }
    let lines =
      problems.isEmpty
      ? served.map { "\($0.address): \(server == "nginx" ? "nginx" : "Apache")\(unread($0))" }
      : problems
    return ControlReply(
      status: siteFailure == nil && problems.isEmpty ? 0 : 1,
      text: siteFailure ?? lines.joined(separator: "\n"))
  }

  private func usePHP(_ words: [String], in folder: String) async -> ControlReply {
    let parts = Self.parts(of: ["use", "php"] + words)
    let named = parts.values["--site"]
    guard let wanted = parts.words.dropFirst(2).first else {
      return ControlReply(
        status: 64,
        text: "Say which PHP version: \(Self.form("use php")). Here: \(Self.list(phpLines))")
    }
    guard let line = phpLine(wanted) else { return noSuchPHP(wanted) }
    if let found = branch(named: named ?? ".", from: folder) { return hasNoSettings(found) }
    let here = named.map { sites(named: $0, from: folder) } ?? sites(at: folder)
    guard let project = here.first?.folder else {
      return named != nil
        ? noSuchSite()
        : ControlReply(
          status: 1,
          text: "No site serves \(folder): nothing was changed. Name one: "
            + way("use_php", ["line": line, "site": "<site>"])
            + ". Sites: \(Self.list(sites.map(\.name)))")
    }
    do {
      try "\(line)\n".write(
        to: project.appending(path: ".php-version"), atomically: true, encoding: .utf8)
    } catch {
      return ControlReply(status: 1, text: error.localizedDescription)
    }
    clearSiteFailure()
    let served = here.filter { $0.proxy == nil || $0.php != nil }
    for site in served { await change(site.name) { $0.php = line } }
    let whom = served.isEmpty ? "Terminal" : served.map(\.address).joined(separator: ", ")
    return ControlReply(
      status: siteFailure == nil ? 0 : 1,
      text: siteFailure ?? "PHP \(line) for \(whom) in \(project.path)")
  }
}

// note: an alert that is not run as a modal one: a modal alert holds the main actor, and with it
// every other command and the window, until the person answers.
@MainActor private final class OpenQuestion: NSObject {
  private let alert = NSAlert()
  private var done: CheckedContinuation<Bool, Never>?

  init(_ question: String, _ detail: String, yes: String, no: String) {
    super.init()
    (alert.messageText, alert.informativeText) = (question, detail)
    for title in [yes, no] { alert.addButton(withTitle: title) }
    alert.buttons[1].keyEquivalent = "\u{1b}"
    alert.layout()
    for button in alert.buttons { (button.target, button.action) = (self, #selector(press)) }
  }

  func answer() async -> Bool {
    await withCheckedContinuation {
      done = $0
      guard !runsTests else { return }
      NSApp.activate()
      alert.window.level = .modalPanel
      alert.window.center()
      alert.window.makeKeyAndOrderFront(nil)
    }
  }

  @objc private func press(_ button: NSButton) { end(button === alert.buttons[0]) }

  func end(_ isYes: Bool) {
    alert.window.orderOut(nil)
    done?.resume(returning: isYes)
    done = nil
  }
}
