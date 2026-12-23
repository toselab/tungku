import AppKit
import Core
import Foundation

extension AppModel {
  static var usage: [(words: String, meaning: String)] {
    [
      ("check", "check the setup of this Mac"),
      ("list", "sites, services, PHP versions and languages, read from the files"),
    ] + commandUsage + [("mcp", "serve AI agents over standard input and output")]
  }

  static let commandUsage = [
    ("status", "sites and services, tab-separated, with what runs"),
    ("start <service|site|all>", "start a service, such as mysql-8.4, or a site with what it uses"),
    ("stop <service|site|all>", "stop a service, or a site and the services only it started"),
    ("restart <service>", "stop and start a service"),
    ("site add <folder> [name]", "serve a folder at https://name.local"),
    (
      "site new <framework> <name>",
      "make a new project and serve it; alone it prints the frameworks and the options"
    ),
    ("site remove <name>", "stop serving a site; its folder stays"),
    ("site uses <name> [add|remove <service>]", "what a site's Start starts, or change it"),
    ("site at-open <name> on|off", "start the site when \(appName) opens"),
    ("site sleeps <name> on|off", "stop the site when unused, start it at a request"),
    ("site name <site> [words]", "the name shown in the sidebar; without words it is printed"),
    ("site port <site> <port|none>", "the port of a site's own server, or none for files and PHP"),
    ("site env <site> [KEY=VALUE…]", "a site's own values; KEY= removes one, alone it prints them"),
    ("site setup <site>", "install the packages and build what a cloned project still needs"),
    ("open <site>", "open a site in the browser, started first when it is not running"),
    ("db list", "databases of the running database servers"),
    ("db create <name> [server]", "make an empty database"),
    ("db backup <name> [server]", "save a backup and print its file"),
    ("logs <site|service> [-f]", "the end of a log; -f keeps following it"),
    ("mail", "open the caught mail"),
    ("install <name> [line]", "install from the list, such as php 8.4"),
    (
      "update [name]",
      "install the newer versions and builds the list has, for all that is installed or for one"
    ),
    ("remove <name> [line]", "remove an installed program, such as php 8.3; its data stays"),
    ("use php <line>", "set the PHP version of this folder and its site"),
    ("use <apache|nginx> [site]", "set the web server of a site, or of this folder's site"),
    ("quit", "stop every service and quit"),
  ]

  func answer(_ request: ControlRequest) async -> ControlReply {
    await Wording.$isPlain.withValue(true) { await answerPlainly(request) }
  }

  private func answerPlainly(_ request: ControlRequest) async -> ControlReply {
    var words = request.arguments
    let verb = words.isEmpty ? "status" : words.removeFirst()
    if request.isAgent, let refusal = refusal(verb, words) {
      return ControlReply(status: 77, text: refusal)
    }
    let rest = Array(words.dropFirst())
    switch (verb, words.first) {
    case ("status", _): return ControlReply(text: statusText)
    case ("start", _), ("stop", _), ("restart", _): return await run(verb, words)
    case ("site", "add"): return await addSite(rest, from: request.folder)
    case ("site", "new"): return await newSite(rest, isAgent: request.isAgent)
    case ("site", "remove"): return await withSite(rest.first) { await self.removeSite($0) }
    case ("site", "uses"): return await uses(rest)
    case ("site", "at-open"):
      guard let isOn = ["on": true, "off": false][rest.dropFirst().first ?? ""] else {
        return ControlReply(status: 64, text: "Say on or off: site at-open <name> on|off")
      }
      return await withSite(rest.first) { site in
        await self.change(site.name) { $0.startsAtOpen = isOn ? true : nil }
      }
    case ("site", "sleeps"):
      guard let isOn = ["on": true, "off": false][rest.dropFirst().first ?? ""] else {
        return ControlReply(status: 64, text: "Say on or off: site sleeps <name> on|off")
      }
      return await withSite(rest.first) { site in
        await self.change(site.name) { $0.sleeps = isOn ? true : nil }
      }
    case ("site", "name"):
      let title = rest.dropFirst().joined(separator: " ")
      if title.isEmpty, let site = sites.first(where: { $0.name == siteName(rest.first) }) {
        return ControlReply(text: site.title ?? site.name)
      }
      return await withSite(rest.first) { site in
        await self.change(site.name) { $0.title = title }
      }
    case ("site", "port"):
      let entry = rest.dropFirst().first ?? ""
      guard entry == "none" || Int(entry).map((1...65535).contains) == true else {
        return ControlReply(status: 64, text: "Say a port or none: site port <site> <port|none>")
      }
      return await withSite(rest.first) { site in
        await self.change(site.name) { $0.proxy = Int(entry) }
      }
    case ("site", "env"): return await values(rest)
    case ("site", "setup"):
      guard let site = sites.first(where: { $0.name == siteName(rest.first) }) else {
        return await withSite(rest.first) { _ in }
      }
      let done = await setUp(site, setupSteps(for: site).filter(\.isOn))
      return ControlReply(
        status: done.isDone ? 0 : 1,
        text: done.lines.isEmpty ? "Nothing to set up." : done.lines.joined(separator: "\n"))
    case ("remove", _): return await removeProgram(words)
    case ("open", _):
      return await withSite(words.first) { await self.open($0) }
    case ("db", _): return await database(words.first ?? "list", rest)
    case ("logs", _): return logs(words)
    case ("mail", _):
      return await openMail()
        ? ControlReply(text: "Opened.") : ControlReply(status: 1, text: "Mailpit is not running.")
    case ("install", _): return await install(words, askingFirst: request.isAgent)
    case ("update", _):
      let updated = await installUpdates(of: words.first?.lowercased()).map {
        "\($0.name) \($0.version)"
      }
      return ControlReply(
        status: installFailure == nil ? 0 : 1,
        text: installFailure
          ?? (updated.isEmpty ? "Nothing to update." : updated.joined(separator: "\n")))
    case ("use", "php"): return await usePHP(rest.first, in: request.folder)
    case ("use", "apache"), ("use", "nginx"):
      return await useServer(words[0], for: rest.first, in: request.folder)
    case ("quit", _):
      quitsByCommand = true
      NSApp.perform(#selector(NSApplication.terminate(_:)), with: nil, afterDelay: 0.1)
      return ControlReply(text: "Quitting.")
    default: return ControlReply(status: 64, text: "Not a command: \(verb). Try help.")
    }
  }

  private func refusal(_ verb: String, _ words: [String]) -> String? {
    let place = "\(appName)'s Settings, Terminal & Agents"
    guard agentSetting("agentsAllowed", default: false) else {
      return "AI agents are switched off in \(place)."
    }
    switch (verb, words.first) {
    case ("status", _), ("logs", _), ("db", "list"): return nil
    case ("start", _), ("stop", _), ("restart", _):
      return agentSetting("agentsMayRun", default: true)
        ? nil : "Starting and stopping is switched off for agents in \(place)."
    case ("site", "add"), ("site", "new"), ("db", "create"):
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
    NSApp.activate()
    let alert = NSAlert()
    (alert.messageText, alert.informativeText) = (question, detail)
    alert.addButton(withTitle: yes)
    alert.addButton(withTitle: Wording.$isPlain.withValue(false) { localized("Don't Install") })
    return alert.runModal() == .alertFirstButtonReturn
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
    let siteLines = sites.map { site in
      [
        "site", site.name, address(of: site)?.absoluteString ?? site.address, site.folder.path,
        site.php.map { "PHP \($0)" } ?? "-", status(of: site).text,
      ].joined(separator: "\t")
    }
    let serviceLines = services.map {
      ["service", $0.id, $0.title, "127.0.0.1:\($0.port)", $0.status].joined(separator: "\t")
    }
    return (siteLines + serviceLines).joined(separator: "\n")
  }

  private func siteName(_ entry: String?) -> String? {
    entry.map { $0.hasSuffix(".local") ? String($0.dropLast(6)) : $0 }
  }

  private func sites(at folder: String) -> [Site] {
    let path = { (folder: URL) in folder.resolvingSymlinksInPath().path + "/" }
    let holding = sites.filter { path(URL(filePath: folder)).hasPrefix(path($0.folder)) }
    let deepest = holding.map { path($0.folder).count }.max()
    return holding.filter { path($0.folder).count == deepest }
  }

  private func services(named name: String?) -> [ServiceModel] {
    guard let wanted = name?.lowercased() else { return [] }
    if wanted == "all" { return services }
    return services.filter {
      [$0.id, $0.kind.id, $0.kind.name.lowercased(), $0.title.lowercased()].contains(wanted)
    }
  }

  private func run(_ verb: String, _ words: [String]) async -> ControlReply {
    let earlier = lastServiceCommand
    let turn = Task {
      _ = await earlier?.value
      return await runInTurn(verb, words)
    }
    lastServiceCommand = turn
    return await turn.value
  }

  private func runInTurn(_ verb: String, _ words: [String]) async -> ControlReply {
    guard let name = words.first else {
      return ControlReply(status: 64, text: "Name a service: \(verb) <service|all>")
    }
    let chosen = services(named: name)
    if name.lowercased() == "all" {
      startedSites = verb == "stop" ? [] : Set(sites.map(\.name))
      heldSites = verb == "stop" ? Set(sites.filter { $0.sleeps == true }.map(\.name)) : []
      await web?.hold(heldSites)
      await web?.start(onlySitesNamed: startedSites)
    }
    guard !chosen.isEmpty else {
      guard let site = sites.first(where: { $0.name == siteName(name) }) else {
        return ControlReply(
          status: 1,
          text: "No such service or site. Installed: "
            + (services.map(\.id) + sites.map(\.name)).joined(separator: ", "))
      }
      if verb != "start" { await stop(site) }
      if verb != "stop" { await start(site) }
      let status = status(of: site)
      return ControlReply(
        status: status.level == .attention || (verb != "stop" && status.level != .running) ? 1 : 0,
        text: (["\(site.address): \(status.text)"]
          + uses(of: site).compactMap(\.service).map { "\($0.title): \($0.status)" })
          .joined(separator: "\n"))
    }
    for service in chosen {
      while service.isChanging { try? await Task.sleep(for: .milliseconds(50)) }
      if verb != "start" { await service.stop() }
      if verb != "stop", !service.isRunning { await service.toggle() }
    }
    for _ in 0..<200 where chosen.contains(where: { $0.status == "Starting…" }) {
      try? await Task.sleep(for: .milliseconds(100))
    }
    return ControlReply(
      status: chosen.contains(where: \.needsAttention) ? 1 : 0,
      text: chosen.map { "\($0.title): \($0.status)" }.joined(separator: "\n"))
  }

  private func withSite(_ name: String?, _ action: (Site) async -> Void) async -> ControlReply {
    let wanted = siteName(name)
    guard let site = sites.first(where: { $0.name == wanted }) else {
      return ControlReply(
        status: 1, text: "No such site. Sites: \(sites.map(\.name).joined(separator: ", "))")
    }
    await action(site)
    return ControlReply(status: siteFailure == nil ? 0 : 1, text: siteFailure ?? site.address)
  }

  private func uses(_ words: [String]) async -> ControlReply {
    let name = siteName(words.first)
    let site = { self.sites.first { $0.name == name } }
    guard let found = site() else { return await withSite(words.first) { _ in } }
    if words.count > 1 {
      let addable = servicesToAdd(to: found).map(\.id)
      let removable = uses(of: found).filter(\.canBeRemoved).map(\.id)
      if let id = words.dropFirst(2).first, words[1] == "add", addable.contains(id) {
        await addUse(id, to: found)
      } else if let id = words.dropFirst(2).first, words[1] == "remove", removable.contains(id) {
        await removeUse(id, of: found)
      } else {
        return ControlReply(
          status: 64,
          text: "site uses <name> add|remove <service>. To add: "
            + "\(addable.joined(separator: ", ")). To remove: \(removable.joined(separator: ", "))."
        )
      }
      if let siteFailure { return ControlReply(status: 1, text: siteFailure) }
    }
    let lines = uses(of: site() ?? found).map {
      "\($0.id)\t\($0.service?.status ?? "Not installed")\t\($0.reason)"
    }
    return ControlReply(
      text: lines.isEmpty ? "Nothing but the web server." : lines.joined(separator: "\n"))
  }

  private func addSite(_ words: [String], from folder: String) async -> ControlReply {
    guard let path = words.first else {
      return ControlReply(status: 64, text: "Name the folder: site add <folder> [name]")
    }
    let folder = URL(
      filePath: path, directoryHint: .isDirectory,
      relativeTo: URL(filePath: folder, directoryHint: .isDirectory)
    ).standardizedFileURL
    var site = suggestion(for: folder)
    if words.count > 1 { site.name = siteName(words[1]) ?? "" }
    guard webService != nil else {
      return ControlReply(status: 1, text: "Apache is not installed. First: install httpd")
    }
    guard await addSite(site) else {
      return ControlReply(status: 1, text: siteFailure ?? site.problem ?? "The site was not added.")
    }
    let setup = folder.appending(path: Self.setupFile)
    let isUnread =
      FileManager.default.fileExists(atPath: setup.path)
      && (try? JSONDecoder().decode(SiteSetup.self, from: Data(contentsOf: setup))) == nil
    let lines =
      [address(of: site)?.absoluteString ?? site.address] + (siteFailure.map { [$0] } ?? [])
      + (isUnread ? ["\(Self.setupFile) could not be read: the site was added without it."] : [])
    return ControlReply(status: siteFailure == nil ? 0 : 1, text: lines.joined(separator: "\n"))
  }

  private func database(_ verb: String, _ words: [String]) async -> ControlReply {
    let running = databaseServers.filter { $0.status.hasPrefix("Running") }
    if verb == "list" {
      for server in running { await server.refreshDatabases() }
      return ControlReply(
        text: running.flatMap { server in server.databases.map { "\(server.id)\t\($0)" } }
          .joined(separator: "\n"))
    }
    guard let name = words.first, ["create", "backup"].contains(verb) else {
      return ControlReply(status: 64, text: "db list, db create <name> or db backup <name>")
    }
    let ids = { (servers: [ServiceModel]) in servers.map(\.id).joined(separator: ", ") }
    var holding = running
    if words.count > 1 {
      holding = services(named: words[1]).filter { $0.database != nil }
      guard !holding.isEmpty else {
        return ControlReply(
          status: 1, text: "No such database server. Installed: \(ids(databaseServers))")
      }
    } else if verb == "backup", !running.isEmpty {
      for server in running { await server.refreshDatabases() }
      holding = running.filter { $0.databases.contains(name) }
      guard !holding.isEmpty else {
        return ControlReply(status: 1, text: "No running server has a database named \(name).")
      }
    }
    guard let server = holding.first else {
      return ControlReply(status: 1, text: "No running database server. Start one first.")
    }
    guard holding.count == 1 else {
      return ControlReply(
        status: 1, text: "Name the server: db \(verb) \(name) <server>. Here: \(ids(holding))")
    }
    var text = "\(name) on \(server.title)"
    if verb == "create" {
      await server.createDatabase(name)
    } else {
      text = await server.backUp(name)?.path ?? text
    }
    return ControlReply(
      status: server.databaseFailure == nil ? 0 : 1, text: server.databaseFailure ?? text)
  }

  private func logs(_ words: [String]) -> ControlReply {
    let name = words.first { !$0.hasPrefix("-") && Int($0) == nil }
    let wanted = siteName(name)
    let files =
      sites.first { $0.name == wanted }.map(logs(of:)) ?? services(named: name).map(\.log)
    let present = files.filter { FileManager.default.fileExists(atPath: $0.path) }
    guard !present.isEmpty else {
      return ControlReply(status: 1, text: "No log for that name. Try a site or a service.")
    }
    let lines = words.firstIndex(of: "--lines").flatMap { words.dropFirst($0 + 1).first } ?? "50"
    return ControlReply(
      text: "",
      run: ["/usr/bin/tail", "-n", Int(lines).map(String.init) ?? "50"]
        + (words.contains("-f") ? ["-f"] : []) + present.map(\.path))
  }

  private func install(_ words: [String], askingFirst: Bool) async -> ControlReply {
    let wanted = words.first?.lowercased()
    let matches = { (offer: ServiceOffer) in
      [offer.kind.id, offer.kind.name.lowercased()].contains(wanted)
        && (words.count < 2 || offer.kind.line(ofVersion: offer.entry.version) == words[1])
    }
    guard let offer = offers.first(where: matches) else {
      if let have = listed.first(where: matches) {
        return ControlReply(text: "\(have.title) is installed already.")
      }
      let names = offers.map { "\($0.kind.id) \($0.kind.line(ofVersion: $0.entry.version))" }
      return ControlReply(
        status: 1, text: "Not on the list. Offered: \(names.joined(separator: ", "))")
    }
    if askingFirst, await !personAgrees(toInstall: offer) {
      return ControlReply(status: 77, text: "The person at this Mac said no.")
    }
    await install(offer)
    return ControlReply(
      status: installFailure == nil ? 0 : 1,
      text: installFailure ?? "\(offer.kind.name) \(offer.entry.version) is installed.")
  }

  private func personAgrees(toInstall offer: ServiceOffer) async -> Bool {
    let (question, detail, yes) = Wording.$isPlain.withValue(false) {
      (
        localized("An AI agent asks to install \(offer.title)"),
        localized(
          """
          \(offer.kind.name) \(offer.entry.version) comes from \(appName)'s list of programs. \
          This question can be switched off in Settings, Terminal & Agents.
          """),
        localized("Install")
      )
    }
    return await asksPerson(question, detail, yes)
  }

  // note: the newest version of the framework, and Vite with React; a version or a kind is
  // chosen in the sheet.
  private func newSite(_ words: [String], isAgent: Bool) async -> ControlReply {
    var words = words
    let servers = words.filter { ["--apache", "--nginx"].contains($0) }
    words.removeAll { servers.contains($0) }
    var wanted: String?
    if let at = words.firstIndex(of: "--database"), at + 1 < words.count {
      wanted = words[at + 1]
      words.removeSubrange(at...at + 1)
    }
    let template = SiteTemplate.allCases.first { $0.word == words.first }
    guard words.count == 2, servers.count < 2, let template else {
      return ControlReply(
        status: words.isEmpty ? 0 : 64,
        text: """
          site new <framework> <name> [--apache|--nginx] [--database <server|none>]
          Frameworks: \(SiteTemplate.allCases.map(\.word).joined(separator: ", "))
          Without an option, the web server and the database of Settings, General.
          """)
    }
    let name = words[1]
    if let problem = Site(name: name, folder: URL(filePath: "/")).problem {
      return ControlReply(status: 1, text: problem)
    }
    guard let projects = defaults.string(forKey: "projectsFolder"), !projects.isEmpty else {
      return ControlReply(
        status: 1, text: "Choose the projects folder first, in \(appName)'s Settings, General.")
    }
    let parent = URL(filePath: projects, directoryHint: .isDirectory)
    let folder = parent.appending(path: name)
    guard !FileManager.default.fileExists(atPath: folder.path) else {
      return ControlReply(status: 1, text: "\(folder.path) already exists.")
    }
    guard webService != nil else {
      return ControlReply(status: 1, text: "Apache is not installed. First: install httpd")
    }
    guard servers.isEmpty || template.start == nil else {
      return ControlReply(
        status: 64, text: "\(template.rawValue) starts its own server: leave out \(servers[0]).")
    }
    guard servers != ["--nginx"] || hasNginx else {
      return ControlReply(status: 1, text: "nginx is not installed. First: install nginx")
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
            + databaseServers.map(\.id).joined(separator: ", "))
      }
      guard database.map(fits) != false else {
        return ControlReply(
          status: 64,
          text: template.takesPostgreSQL
            ? "\(template.rawValue) takes a PostgreSQL server, or none."
            : "\(template.rawValue) gets no database: leave out --database.")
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
        guard await personAgrees(toInstall: offer) else {
          return ControlReply(status: 77, text: "The person at this Mac said no.")
        }
      }
    }
    clearSiteFailure()
    let isMade = await createSite(
      named: name, from: .template(template, version: nil), in: parent, php: nil,
      server: usesNginx ? "nginx" : nil, newDatabaseOn: database)
    guard isMade, let site = sites.first(where: { $0.name == name }) else {
      return ControlReply(status: 1, text: siteFailure ?? "The site was not made.")
    }
    let lines =
      [address(of: site)?.absoluteString ?? site.address, site.folder.path]
      + (siteFailure.map { [$0] } ?? [])
    return ControlReply(status: siteFailure == nil ? 0 : 1, text: lines.joined(separator: "\n"))
  }

  private func values(_ words: [String]) async -> ControlReply {
    let pairs = words.dropFirst().map { $0.split(separator: "=", maxSplits: 1).map(String.init) }
    let isKey = { (key: String) in key.wholeMatch(of: /[A-Za-z_][A-Za-z0-9_]*/) != nil }
    let areValues = words.dropFirst().allSatisfy { $0.contains("=") }
    guard areValues, pairs.allSatisfy({ $0.first.map(isKey) == true }) else {
      return ControlReply(status: 64, text: "site env <site> KEY=VALUE…; KEY= removes one")
    }
    let reply = await withSite(words.first) { site in
      guard !pairs.isEmpty else { return }
      await self.change(site.name) { site in
        var values = site.environment ?? [:]
        for pair in pairs { values[pair[0]] = pair.count > 1 ? pair[1] : nil }
        site.environment = values.isEmpty ? nil : values
      }
    }
    guard reply.status == 0, let site = sites.first(where: { $0.name == siteName(words.first) })
    else { return reply }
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
          + names.joined(separator: ", "))
    }
    guard canRemove(kind, version: version) else {
      let users = users(of: kind, version: version).joined(separator: ", ")
      return ControlReply(status: 1, text: "\(kind.name) \(version) is used by: \(users).")
    }
    await remove(kind, version: version)
    return ControlReply(text: "\(kind.name) \(version) is removed. Its data stays.")
  }

  private func useServer(_ server: String, for name: String?, in folder: String) async
    -> ControlReply
  {
    let chosen =
      siteName(name).map { wanted in sites.filter { $0.name == wanted } } ?? sites(at: folder)
    guard !chosen.isEmpty else {
      return ControlReply(
        status: 1, text: "No such site. Sites: \(sites.map(\.name).joined(separator: ", "))")
    }
    guard server == "apache" || hasNginx else {
      return ControlReply(status: 1, text: "nginx is not installed. First: install nginx")
    }
    guard chosen.allSatisfy({ $0.proxy == nil }) else {
      return ControlReply(status: 1, text: "A site with its own server has no web server choice.")
    }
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

  private func usePHP(_ line: String?, in folder: String) async -> ControlReply {
    guard let line, phpLines.contains(line) else {
      return ControlReply(
        status: 1, text: "Not installed. PHP versions here: \(phpLines.joined(separator: ", "))")
    }
    let here = sites(at: folder)
    let folder = here.first?.folder ?? URL(filePath: folder).standardizedFileURL
    do {
      try "\(line)\n".write(
        to: folder.appending(path: ".php-version"), atomically: true, encoding: .utf8)
    } catch {
      return ControlReply(status: 1, text: error.localizedDescription)
    }
    for site in here where site.proxy == nil {
      await change(site.name) { $0.php = line }
    }
    return ControlReply(
      status: siteFailure == nil ? 0 : 1, text: siteFailure ?? "PHP \(line) for \(folder.path)")
  }
}
