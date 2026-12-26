import Core
import Foundation

extension AppModel {
  static let forPeople: Set<String> = [
    "list", "mcp", "version", "help", "site remove", "open", "mail", "update", "remove", "quit",
    "connect", "site note",
  ]

  // note: what an agent may only ask for: the person at the Mac sees the exact text first. No
  // answer within the limit is a no; the same question is not shown twice at once.
  func refusal(_ question: String, _ detail: String, _ yes: String) async -> ControlReply? {
    let asked = "\(question)\n\(detail)"
    guard openQuestions.insert(asked).inserted else {
      return ControlReply(
        status: 75,
        text: "The person at this Mac is being asked this already: wait for the first answer.")
    }
    defer { openQuestions.remove(asked) }
    let limit = questionLimit
    let asking = Task {
      await withTaskGroup(of: Bool?.self) { group in
        group.addTask { await self.asksPerson(question.harmless, detail.harmless, yes) }
        group.addTask {
          try? await Task.sleep(for: limit)
          return nil
        }
        defer { group.cancelAll() }
        return await group.next() ?? nil
      }
    }
    Caller.call?.ends(asking)
    let agrees = await asking.value
    guard let agrees else {
      return ControlReply(
        status: 75,
        text: "The person did not answer within \(limit.components.seconds) seconds, and nothing "
          + "was changed. Tell them what you asked for, then ask again.")
    }
    return agrees ? nil : ControlReply(status: 77, text: "The person at this Mac said no.")
  }

  func refusal(toChange what: String, _ exact: String) async -> ControlReply? {
    let (question, detail, yes) = Wording.$isPlain.withValue(false) {
      (
        localized("An AI agent asks to change \(what)"),
        localized(
          "\(exact)\n\nYou can switch off changes by agents in Settings, Terminal & Agents."),
        localized("Allow")
      )
    }
    return await refusal(question, detail, yes)
  }

  func noSuchSite() -> ControlReply {
    ControlReply(
      status: 1,
      text: webService == nil
        ? "Apache is not installed. First: \(way("install", ["name": "httpd"]))"
        : "No such site. Sites: \(Self.list(sites.map(\.name)))")
  }

  private func onOrOff(_ isOn: Bool) -> String { isOn ? "on" : "off" }

  func siteInfo(_ entry: String?) -> ControlReply {
    guard let site = site(named: entry) else { return noSuchSite() }
    let server =
      site.proxy.map { "its own, on port \($0)" } ?? (site.usesNginx ? "nginx" : "Apache")
    let ofBranches = branches(of: site).map {
      ["branch", address(of: $0)?.absoluteString ?? $0.address, $0.folder.path]
    }
    let ofCommands = (site.commands ?? []).map {
      ["command", $0.name, onOrOff($0.isOn), $0.command]
    }
    let rows =
      [
        ["name", site.label], ["address", address(of: site)?.absoluteString ?? site.address],
        ["folder", site.folder.path], ["type", Self.type(of: site)],
        ["web root", site.webRoot ?? ""], ["php", site.php ?? ""], ["web server", server],
        ["port", site.proxy.map(String.init) ?? "none"],
        ["at-open", onOrOff(site.startsAtOpen == true)], ["sleeps", onOrOff(site.sleeps == true)],
        ["shared", onOrOff(site.isShared)],
        ["public link", onOrOff(publicLinks[site.name] != nil)],
        ["status", statusNow(of: site).text],
        ["uses", uses(of: site).map(\.id).joined(separator: ", ")],
        ["database", site.database.map { "\($0.name) on \($0.server)" } ?? "none linked"],
        ["connections", way("connections", ["name": site.name])],
      ]
      + ofBranches + ofCommands
    return ControlReply(
      text: rows.map(Self.row).joined(separator: "\n"), json: Self.json(object(of: site)))
  }

  private func refusal(toStart command: SiteCommand, in site: Site) async -> ControlReply? {
    await refusal(
      toChange: site.label,
      "\(site.address): \(command.name)\n\(command.command)\n\(site.folder.path)")
  }

  func siteCommands(_ words: [String], isAgent: Bool) async -> ControlReply {
    guard let site = site(named: words.first) else { return noSuchSite() }
    let usage = Self.form("site commands")
    guard words.count > 1 else {
      let lines = (site.commands ?? []).map {
        Self.row([$0.name, onOrOff($0.isOn), status(of: $0, in: site), $0.command])
      }
      let suggested = suggestedCommands(for: site).map { command in
        "\(command.name): \(command.command)"
          + (note(onSuggested: command).map { " (\($0))" } ?? "")
      }
      return ControlReply(
        text: (lines.isEmpty ? ["No commands."] : lines).joined(separator: "\n")
          + (suggested.isEmpty ? "" : "\nSuggested: \(suggested.joined(separator: "; "))"))
    }
    guard words.count > 2, ["add", "remove", "on", "off"].contains(words[1]) else {
      return ControlReply(status: 64, text: usage)
    }
    clearSiteFailure()
    let slug = SiteCommand(name: words[2], command: "").slug
    let own = (site.commands ?? []).first { $0.slug == slug }
    if words[1] == "add" {
      let command = words.dropFirst(3).joined(separator: " ")
      guard !command.isEmpty, own == nil else {
        return ControlReply(
          status: own == nil ? 64 : 1,
          text: own == nil ? usage : "\(words[2]) is a command already.")
      }
      let added = SiteCommand(name: words[2], command: command, runs: true)
      var changed = site
      changed.commands = (site.commands ?? []) + [added]
      if let problem = changed.problem { return ControlReply(status: 1, text: problem) }
      if isAgent, let refusal = await refusal(toStart: added, in: site) { return refusal }
      await change(site.name) { $0.commands = ($0.commands ?? []) + [added] }
    } else {
      guard let own else {
        return ControlReply(
          status: 1,
          text: "No such command. Here: \(Self.list((site.commands ?? []).map(\.name)))")
      }
      let action = words[1]
      if isAgent, action == "on", !own.isOn,
        let refusal = await refusal(toStart: own, in: site)
      {
        return refusal
      }
      await change(site.name) { site in
        if action == "remove" {
          site.commands?.removeAll { $0.slug == slug }
          if site.commands?.isEmpty == true { site.commands = nil }
        } else if let index = site.commands?.firstIndex(where: { $0.slug == slug }) {
          site.commands?[index].runs = action == "on" ? true : nil
        }
      }
    }
    if let siteFailure { return ControlReply(status: 1, text: siteFailure) }
    let isStarted = startedSites.contains(site.name) && webService?.isRunning == true
    if ["add", "on"].contains(words[1]), isStarted { _ = await settledStatus(of: site) }
    let listed = await siteCommands([site.name], isAgent: false)
    let id = WebServer.commandID(site, SiteCommand(name: words[2], command: ""))
    guard isStarted, words[1] != "remove", case .exited? = commandStates[id] else { return listed }
    return ControlReply(
      status: 1,
      text: ([listed.text] + (await reasons(for: self.site(named: site.name) ?? site)))
        .joined(separator: "\n"))
  }

  func hasConnection(_ service: ServiceModel) -> Bool {
    !envLines(of: service, database: "", for: nil).isEmpty
  }

  private func noSuchConnection() -> ControlReply {
    ControlReply(
      status: 1,
      text: "Not a server with a connection, and not a site. Here: "
        + Self.list(services.filter(hasConnection).map(\.id) + sites.map(\.name)))
  }

  private static let wrongDatabase = ControlReply(
    status: 64, text: "A database's name has letters, digits and underscores.")

  private func connection(
    of service: ServiceModel, database: String?, for site: Site? = nil
  ) -> [String] {
    let takesDatabase = service.database != nil
    let own = takesDatabase ? site.flatMap { Connections.ownUser(inEnvOf: $0.folder) } : nil
    let unnamed =
      "not named: \(way("connections", ["name": service.id, "database": "<database>"]))"
      + (service.databases.isEmpty ? "" : ". Here: \(service.databases.joined(separator: ", "))")
    return [
      "service\t\(service.id)\t\(service.title)\t\(service.status)", "host\t127.0.0.1",
      "port\t\(service.port)",
    ]
      + (service.kind.keys.isEmpty
        ? own.map {
          ["user\t\($0)\tthe project's own", "password\tthe one in the project's .env"]
        } ?? ["user\t\(service.kind.user ?? "none")", "password\tnone, leave it empty"]
        : service.kind.keys.map { "\($0.id.lowercased())\t\($0.value)" })
      + (takesDatabase ? ["database\t\(database ?? unnamed)"] : [])
      + ["For .env:"]
      + envLines(of: service, database: database ?? "", for: site).map(Connections.withoutPassword)
  }

  private func object(
    of service: ServiceModel, database: String?, for site: Site? = nil
  ) -> [String: Any] {
    let env = envLines(of: service, database: database ?? "", for: site).map { line in
      let line = Connections.withoutPassword(line)
      return (String(line.prefix { $0 != "=" }), String(line.drop { $0 != "=" }.dropFirst()))
    }
    var row: [String: Any] = [
      "service": service.id, "title": service.title, "status": service.status,
      "running": service.isRunning, "host": "127.0.0.1", "port": service.port,
      "env": Dictionary(env) { $1 },
    ]
    if service.database != nil,
      let own = site.flatMap({ Connections.ownUser(inEnvOf: $0.folder) })
    {
      row["user"] = own
    } else if service.kind.keys.isEmpty {
      (row["user"], row["password"]) = (service.kind.user ?? "", "")
    } else {
      row["keys"] = Dictionary(service.kind.keys.map { ($0.id.lowercased(), $0.value) }) { $1 }
    }
    if service.database != nil {
      (row["database"], row["databases"]) = (database, service.databases)
    }
    return row
  }

  private func databaseUsed(by site: Site) -> (server: ServiceModel, name: String)? {
    if let link = site.database, let server = services.first(where: { $0.id == link.server }) {
      return (server, link.name)
    }
    return databaseInEnv(of: site).flatMap { named in named.server.map { ($0, named.name) } }
  }

  func connections(_ words: [String]) async -> ControlReply {
    var chosen = services(named: words.first).filter(hasConnection)
    let database = words.dropFirst().first
    if let word = database, let site = chosen.isEmpty ? nil : site(named: word) {
      let isDatabase = chosen.contains { $0.databases.contains(word) }
      let name =
        isDatabase
        ? word
        : databaseUsed(by: site)?.name ?? Connections.databaseNamed(inEnvOf: site.folder)?.name
          ?? Connections.databaseName(for: site.name)
      return ControlReply(
        text: (["site\t\(site.name)"]
          + chosen.map { connection(of: $0, database: name, for: site).joined(separator: "\n") })
          .joined(separator: "\n\n"),
        json: Self.json([
          "site": site.name,
          "connections": chosen.map { object(of: $0, database: name, for: site) },
        ]))
    }
    guard database.map(Database.isValidName) != false else { return Self.wrongDatabase }
    var next = ""
    if let database {
      let running = chosen.filter { $0.database != nil && $0.isRunning }
      for server in running { await server.refreshDatabases() }
      let holding = running.filter { $0.databases.contains(database) }
      if !holding.isEmpty { chosen = holding }
      if holding.isEmpty, let server = running.first(where: { $0.database?.isSQL == true }) {
        let one = running.count == 1 ? server.id : "<server>"
        next =
          "\n\nNo running server has the database \(database). Next: "
          + way("database_create", ["name": database, "server": one])
      }
    }
    guard chosen.isEmpty else {
      return ControlReply(
        text: chosen.map { connection(of: $0, database: database).joined(separator: "\n") }
          .joined(separator: "\n\n") + next,
        json: Self.json(["connections": chosen.map { object(of: $0, database: database) }]))
    }
    guard let site = site(named: words.first) else { return noSuchConnection() }
    let link = databaseUsed(by: site)
    let ofDatabase = link.map {
      connection(of: $0.server, database: database ?? $0.name, for: site)
    }
    let stores = services.filter { $0.kind.category == .store }
    let name = database ?? link?.name ?? Connections.databaseName(for: site.name)
    let others = (mailAndCaches + stores).map { connection(of: $0, database: name, for: site) }
    let steps = [
      way("database_create", ["name": name, "server": "<server>"]),
      way("site_write_env", ["name": site.name, "service": "<server>", "database": name]),
    ]
    let servers = databaseServers.map(\.id)
    let missing = [
      "database\tnone is linked: \(steps.joined(separator: ", then ")). Servers: "
        + Self.list(servers)
    ]
    let file = site.folder.appending(path: ".env").path
    let head = "site\t\(site.name)\t\(file)"
    var told: [String: Any] = [
      "site": site.name, "envFile": file,
      "connections":
        (link.map {
          [object(of: $0.server, database: database ?? $0.name, for: site)]
        } ?? []) + (mailAndCaches + stores).map { object(of: $0, database: name, for: site) },
    ]
    if link == nil {
      told["unlinkedDatabase"] = ["name": name, "servers": servers, "commands": steps]
    }
    return ControlReply(
      text: ([[head]] + [ofDatabase ?? missing] + others).map { $0.joined(separator: "\n") }
        .joined(separator: "\n\n"), json: Self.json(told))
  }

  func writeEnv(_ words: [String], isAgent: Bool) async -> ControlReply {
    guard let site = site(named: words.first) else { return noSuchSite() }
    let file = site.folder.appending(path: ".env")
    guard let text = try? String(contentsOf: file, encoding: .utf8) else {
      return ControlReply(
        status: 1,
        text: "There is no \(file.path). Make it first, from .env.example or with "
          + way("site_setup", ["name": site.name]))
    }
    var lines = connectionLines(for: site)
    var next =
      databaseUsed(by: site) != nil || databaseServers.isEmpty
      ? ""
      : "\nNo database is linked: "
        + way(
          "site_write_env",
          ["name": site.name, "service": "<server>", "database": "<database>"])
    if let wanted = words.dropFirst().first {
      let chosen = services(named: wanted).filter(hasConnection)
      guard chosen.count == 1, let service = chosen.first else {
        return chosen.isEmpty
          ? noSuchConnection()
          : ControlReply(
            status: 1, text: "Say which: \(chosen.map(\.id).joined(separator: ", "))")
      }
      let linked = site.database.flatMap { $0.server == service.id ? $0.name : nil }
      let name =
        words.dropFirst(2).first ?? linked ?? Connections.databaseNamed(inEnvOf: site.folder)?.name
        ?? Connections.databaseName(for: site.name)
      guard Database.isValidName(name) else { return Self.wrongDatabase }
      (lines, next) = (envLines(of: service, database: name, for: site), "")
      if service.database?.isSQL == true, service.isRunning {
        await service.refreshDatabases()
        if !service.databases.contains(name) {
          next = "\nNext: \(way("database_create", ["name": name, "server": service.id]))"
        }
      }
    }
    let merged = Connections.merge(lines, into: text)
    let keys = merged.changed + merged.added
    if lines.contains(where: { $0.hasPrefix("DB_HOST=") }),
      let own = Connections.ownUser(inEnvOf: site.folder)
    {
      next = "\nThe project's own database user \(own) and its password stay as they are." + next
    }
    guard !keys.isEmpty else {
      return ControlReply(text: "Nothing to change: \(file.path) has these values.\(next)")
    }
    if isAgent {
      let exact = lines.filter { keys.contains(String($0.prefix { $0 != "=" })) }
      if let refusal = await refusal(
        toChange: site.label,
        ([file.path] + exact.map(Connections.withoutPassword)).joined(separator: "\n"))
      {
        return refusal
      }
    }
    let copy: URL?
    do {
      copy = try Connections.write(lines, toEnvOf: site.folder, copyNamed: envCopyName)
    } catch {
      return ControlReply(status: 1, text: error.localizedDescription)
    }
    let keeps = startedSites.contains(site.name) && (site.commands ?? []).contains(where: \.isOn)
    if keeps {
      next +=
        "\nThe site's running commands keep the old values until it is started again: "
        + way("restart", ["name": site.name])
    }
    let told = [("Changed", merged.changed), ("Added", merged.added)].filter { !$1.isEmpty }
      .map { "\($0): \($1.joined(separator: ", "))" }
    let kept = copy.map { ["The file as it was: \($0.lastPathComponent)"] } ?? []
    return ControlReply(text: ([file.path] + told + kept).joined(separator: "\n") + next)
  }

  private func modules(ofPHP line: String) async -> Set<String> {
    let php = launcherFolder.appending(path: "php\(line)").path
    let said = await Task.detached { (try? Tool.run(php, ["-m"])) ?? "" }.value
    return Set(
      said.split(whereSeparator: \.isNewline).map { $0.lowercased() }
        .filter { !$0.hasPrefix("[") }.map { $0 == "zend opcache" ? "opcache" : $0 })
  }

  // note: every format is tried on a small picture, since a library may name one it cannot
  // write; a PDF is not read here, which needs Ghostscript.
  nonisolated private static let triesFormats = #"""
    $found = [];
    $formats = ['jpeg', 'png', 'gif', 'webp', 'avif', 'heic', 'jxl', 'tiff', 'bmp', 'svg', 'pdf'];
    $svg = '<svg xmlns="http://www.w3.org/2000/svg" width="9" height="9"/>';
    $works = function ($work) { try { return @$work(); } catch (Throwable $e) { return false; } };
    foreach (['gd', 'imagick'] as $library) {
      if (!extension_loaded($library)) continue;
      $found[$library] = ['reads' => [], 'writes' => []];
      foreach ($formats as $name) {
        $made = $works(function () use ($library, $name) {
          if ($library === 'gd') {
            $write = "image$name";
            if (!function_exists($write)) return '';
            ob_start();
            try {
              return $write(imagecreatetruecolor(16, 16)) ? ob_get_contents() : '';
            } finally { ob_end_clean(); }
          }
          $image = new Imagick();
          $image->newImage(16, 16, 'red', $name);
          return $name === 'svg' ? '' : $image->getImageBlob();
        });
        if ($made) $found[$library]['writes'][] = $name;
        $given = $name === 'svg' ? $svg : ($name === 'pdf' ? '' : $made);
        if ($given && $works(function () use ($library, $given) {
          return $library === 'gd'
            ? imagecreatefromstring($given) : (new Imagick())->readImageBlob($given);
        })) $found[$library]['reads'][] = $name;
      }
    }
    echo json_encode($found);
    """#

  private func formats(ofPHP line: String) async -> [String: [String: [String]]] {
    let key = "\(phpVersions[line] ?? line) \(isOn("imagick", ofPHP: line))"
    if let known = imageFormats[key] { return known }
    let php = launcherFolder.appending(path: "php\(line)").path
    let said = await Task.detached { try? Tool.run(php, ["-r", Self.triesFormats]) }.value
    let found = said.flatMap {
      try? JSONDecoder().decode([String: [String: [String]]].self, from: Data($0.utf8))
    }
    imageFormats[key] = found
    return found ?? [:]
  }

  private func switchable(ofPHP line: String) -> [String] {
    let loadable = PHP.lines(in: locations)[line].map(PHP.loadable) ?? []
    return extensions(ofPHP: line) + (loadable.contains("xdebug") ? ["xdebug"] : [])
  }

  private func isOn(_ name: String, ofPHP line: String) -> Bool {
    name == "xdebug" ? phpOptions.usesXdebug : phpOptions.uses(name, in: line)
  }

  func phpExtensions(_ words: [String]) async -> ControlReply {
    var words = words
    let line = phpLine(words.last)
    if line != nil { words.removeLast() }
    guard let line = line ?? phpLines.first else { return noSuchPHP(nil) }
    let switchable = switchable(ofPHP: line)
    if let action = words.first {
      let isSwitch = ["on", "off"].contains(action)
      guard words.count == (isSwitch ? 2 : 0) else {
        let unknown = words.dropFirst(isSwitch ? 2 : 0).first
        return unknown.map(noSuchPHP) ?? ControlReply(status: 64, text: Self.form("php ext"))
      }
      let name = words[1].lowercased()
      guard switchable.contains(name) else {
        let built = await modules(ofPHP: line).contains(name)
        return ControlReply(
          status: 1,
          text: built
            ? "\(name) is built into PHP \(line): it is always on."
            : "\(name) is not made for PHP \(line). To switch: "
              + switchable.joined(separator: ", "))
      }
      if name == "xdebug" {
        phpOptions.usesXdebug = action == "on"
      } else {
        phpOptions.set(name, on: action == "on", in: line)
      }
      return ControlReply(
        text: "\(name)\t\(action)\t\(name == "xdebug" ? "every PHP version" : "PHP \(line)")")
    }
    let loaded = await modules(ofPHP: line)
    let builtIn = loaded.subtracting(switchable).sorted()
    return ControlReply(
      text: (switchable.map { "\($0)\t\(onOrOff(isOn($0, ofPHP: line)))" }
        + builtIn.map { "\($0)\tbuilt in" }).joined(separator: "\n"))
  }

  // note: PHP itself is asked: the line stands in a file it reads after its own ones, and what
  // it says at its start with the line, and not without it, is the reason. A key PHP does not
  // know passes when it belongs to an extension that is switched off, or loads one. PHP before
  // 8.2 says nothing about a value that is no number.
  private func problem(with setting: String, of key: String, ofPHP line: String) async -> String? {
    let ownKey =
      key == "extension" || key == "zend_extension"
      || switchable(ofPHP: line).contains { key.hasPrefix("\($0).") && !isOn($0, ofPHP: line) }
    let php = launcherFolder.appending(path: "php\(line)").path
    return await Task.detached {
      let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
      let file = folder.appending(path: "php.ini")
      defer { try? FileManager.default.removeItem(at: folder) }
      let ask = { () -> [String] in
        let said: String
        do {
          said = try Tool.run(
            php,
            [
              "-d", "display_errors=1", "-d", "display_startup_errors=1", "-d", "log_errors=0",
              "-r", "echo PHP_EOL, 'known ', (int) (ini_get($argv[1]) !== false);", key,
            ],
            environment: ProcessInfo.processInfo.environment
              .merging(["PHP_INI_SCAN_DIR": folder.path]) { $1 })
        } catch {
          said = (error as? ToolFailure)?.output ?? error.localizedDescription
        }
        return said.split(whereSeparator: \.isNewline).map(String.init)
      }
      try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      let before = ask()
      try? "\(setting)\n".write(to: file, atomically: true, encoding: .utf8)
      let now = ask()
      if let new = now.first(where: { !$0.hasPrefix("known ") && !before.contains($0) }) {
        return new.replacing(" in Unknown on line 0", with: "")
          .replacing(/\s+in \S*php\.ini on line \d+/, with: "")
      }
      return ownKey || now.contains("known 1") ? nil : "PHP \(line) knows no setting \(key)."
    }.value
  }

  // note: a number is known by the value in effect; for a switch, shown as 0 or 1, only a value
  // that begins with a digit is judged. In Terminal max_execution_time is 0 whatever is set, so
  // a key named after an amount is never taken for a switch.
  private func unreadNumber(_ value: String, of key: String, ofPHP line: String) async -> String? {
    guard line.compare("8.2", options: .numeric) == .orderedAscending, key != "error_reporting",
      !value.contains("${")
    else { return nil }
    let php = launcherFolder.appending(path: "php\(line)").path
    let now = await Task.detached {
      (try? Tool.run(php, ["-r", "echo ini_get($argv[1]);", key])) ?? ""
    }.value.trimmingCharacters(in: .whitespacesAndNewlines)
    let isNumber = { (text: String) in text.wholeMatch(of: /-?[0-9]+(\.[0-9]+)?[KMGkmg]?/) != nil }
    let new = value.trimmingCharacters(in: ["\"", "'", " "])
    let isWord = ["on", "off", "yes", "no", "true", "false", "none", "null", ""]
      .contains(new.lowercased())
    let isAmount = key.contains(/max_|time|_size|_limit|length|depth/)
    let isSwitch = ["0", "1"].contains(now) && !isAmount
    guard isNumber(now), !isNumber(new), !isWord, !isSwitch || new.first?.isNumber == true else {
      return nil
    }
    return "\(key) is a number, now \(now), and PHP \(line) would read \"\(new)\" as another value "
      + "without a word: write it as 512M or 30."
  }

  func phpSettings(_ words: [String], isAgent: Bool) async -> ControlReply {
    guard let line = phpLine(words.first) else {
      return words.isEmpty
        ? ControlReply(
          status: 64, text: "\(Self.form("php ini")). PHP versions here: \(Self.list(phpLines))")
        : noSuchPHP(words.first)
    }
    let file = extraSettings(ofPHP: line)
    let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
    let own = text.split(whereSeparator: \.isNewline).map(String.init)
    guard let key = words.dropFirst().first else {
      let set = own.filter { !$0.hasPrefix(";") && $0.contains("=") }
      return ControlReply(
        text: ([file.path] + (set.isEmpty ? ["No lines of your own."] : set))
          .joined(separator: "\n"))
    }
    let value = words.dropFirst(2).joined(separator: " ")
    guard key.wholeMatch(of: /[A-Za-z][A-Za-z0-9_.]*/) != nil,
      !value.contains(where: \.isNewline)
    else {
      return ControlReply(status: 64, text: "A key is letters, digits, dots and underscores.")
    }
    guard words.count > 2 else {
      let php = launcherFolder.appending(path: "php\(line)").path
      let inEffect = await Task.detached {
        (try? Tool.run(php, ["-r", "echo ini_get($argv[1]);", key])) ?? ""
      }.value
      return ControlReply(text: "\(key) = \(inEffect)")
    }
    let unread = await unreadNumber(value, of: key, ofPHP: line)
    if let problem =
      if let unread { unread } else {
        await problem(with: "\(key) = \(value)", of: key, ofPHP: line)
      }
    {
      return ControlReply(status: 1, text: "\(problem)\nNothing was changed.")
    }
    if isAgent,
      let refusal = await refusal(
        toChange: "PHP \(line)", "php.ini, PHP \(line)\n\(key) = \(value)")
    {
      return refusal
    }
    let isKey = { (line: String) in
      line.split(separator: "=").first?.trimmingCharacters(in: .whitespaces) == key
    }
    var lines = own.filter { !isKey($0) }
    lines.append("\(key) = \(value)")
    do {
      try (lines.joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
    } catch {
      return ControlReply(status: 1, text: error.localizedDescription)
    }
    applyEditedSettings()
    return ControlReply(text: "\(key) = \(value)\tPHP \(line)\t\(file.path)")
  }

  private static func word(_ text: String) -> String {
    text.replacing(/([a-z])([A-Z])/) { "\($0.1)-\($0.2)" }.lowercased()
      .replacing(" ", with: "-")
  }

  private func settings(
    of service: ServiceModel
  ) -> [(name: String, value: String, choices: [String], command: String)] {
    service.kind.options.map { option in
      let (word, choices) = (Self.word(option.id), option.choices.map { Self.word($0.title) })
      let own = service.kind.ownValue(of: option, for: service.program, in: locations)
      return (
        word,
        own.map { "\(ServiceKind.ownSettingsName) says \($0), which wins" }
          ?? choices[choice(of: option, for: service)], choices,
        way("service_settings", ["service": service.id, "setting": word, "choice": "<choice>"])
      )
    }
      + ports(of: service).map { name, port in
        (
          name, String(port), [],
          way("service_settings", ["service": service.id, "setting": name, "choice": "<port>"])
        )
      }
  }

  private func settingLines(of service: ServiceModel) -> [String] {
    settings(of: service).map {
      let choices =
        $0.choices.isEmpty
        ? "a free port from \(service.kind.lowestPort)" : $0.choices.joined(separator: " | ")
      return "\($0.name)\t\($0.value)\t\(choices)\t\($0.command)"
    }
      + (service.kind.extraSettings(of: service.program, in: locations).map {
        ["my.cnf\t\($0.path)\tyour own lines; the server reads them when it starts"]
      } ?? [])
  }

  func serviceSettings(_ words: [String]) async -> ControlReply {
    let chosen = services(named: words.first)
    guard chosen.count == 1, let service = chosen.first, words.first != "all" else {
      return ControlReply(
        status: words.isEmpty ? 64 : 1,
        text: "\(Self.form("set")). Services: \(Self.list(services.map(\.id)))")
    }
    guard words.count > 1 else {
      return ControlReply(text: settingLines(of: service).joined(separator: "\n"))
    }
    if ports(of: service).contains(where: { $0.name == words[1] }) {
      return await setPort(words[1], words.dropFirst(2).first, of: service)
    }
    guard let option = service.kind.options.first(where: { Self.word($0.id) == words[1] }),
      words.count == 3,
      let index = option.choices.firstIndex(where: { Self.word($0.title) == words[2].lowercased() })
    else {
      return ControlReply(
        status: 1,
        text: (["Not a setting or a choice."] + settingLines(of: service))
          .joined(separator: "\n"))
    }
    await setChoice(index, of: option, for: service)
    let changed = services(named: service.id).first ?? service
    let outcome = await outcome(of: [changed])
    return ControlReply(
      status: outcome.status,
      text: ((outcome.status == 0 ? [] : [outcome.text]) + settingLines(of: changed))
        .joined(separator: "\n"))
  }

  // note: a finding that a tool can fix is written from the tool's own words, so its command and
  // its arguments are the same thing twice.
  struct Finding {
    let kind: String
    let problem: String
    var service: String?
    var command: String?
    var tool: String?
    var arguments: [String: String] = [:]

    var line: String {
      let step = tool.map { AppModel.way($0, arguments) } ?? command
      return problem + (step.map { ": \($0)" } ?? "")
    }

    var object: [String: Any] {
      var row: [String: Any] = ["kind": kind, "problem": problem]
      (row["service"], row["command"]) = (service, command)
      if let tool { (row["tool"], row["arguments"]) = (tool, arguments) }
      return row
    }

    init(_ kind: String, _ problem: String, run command: String? = nil) {
      (self.kind, self.problem, self.command) = (kind, problem, command)
    }

    init(_ kind: String, _ problem: String, _ tool: String, _ arguments: [String: String]) {
      (self.kind, self.problem, self.tool, self.arguments) = (kind, problem, tool, arguments)
      command = AppModel.command(tool, arguments)
    }
  }

  private static let languageOfMark = [
    "django": "python", "python": "python", "rails": "ruby", "ruby": "ruby", "go": "go",
    "laravelgo": "go", "rust": "rust", "laravelrust": "rust", "elixir": "elixir",
    "phoenix": "elixir", "deno": "deno", "dotnet": "dotnet",
  ]

  // note: by the project's files, for the languages they tell; nil for Java, uv and the others.
  func sites(using kind: ServiceKind, line: String) -> [String]? {
    let isTold =
      Self.languageOfMark.values.contains(kind.id) || [.node, .bun, .pnpm, .erlang].contains(kind)
    guard isTold else { return nil }
    let newest = kind.installed(in: locations).first.map(kind.line)
    return sites.filter { site in
      let read = { (file: String) in
        try? String(contentsOf: site.folder.appending(path: file), encoding: .utf8)
      }
      let hasPackages = read("package.json") != nil
      let packages = ProjectSetup.packageManager(of: site.folder).name
      let isUsed =
        switch kind {
        case .node: hasPackages && packages != "bun"
        case .bun, .pnpm: hasPackages && packages == kind.id
        case .erlang: Self.languageOfMark[site.mark] == "elixir"
        default: Self.languageOfMark[site.mark] == kind.id
        }
      guard isUsed else { return false }
      let asked =
        kind == .node
        ? Launchers.nodeFiles.lazy.compactMap(read).first.flatMap {
          Launchers.nodeLine(askedBy: $0, in: locations)
        }
        : Launchers.versionFiles.first { $0.kind == kind }.flatMap { read($0.file) }.flatMap {
          Launchers.line(askedBy: $0, of: kind, among: kind.installed(in: locations).map(kind.line))
        }
      return (asked ?? newest) == line
    }.map(\.address)
  }

  // note: a gem that the Gemfile keeps for other platforms stands in the lock file too, and
  // Bundler leaves it out here; a gem from Git is not looked for.
  private func missingGems(of site: Site) -> [Finding] {
    let kind = ServiceKind.ruby
    let have = kind.installed(in: locations)
    let read = { (file: String) in
      try? String(contentsOf: site.folder.appending(path: file), encoding: .utf8)
    }
    let asked = read(".ruby-version").flatMap {
      Launchers.line(askedBy: $0, of: kind, among: have.map(kind.line))
    }
    guard let program = have.first(where: { asked == nil || kind.line(of: $0) == asked }),
      let lock = read("Gemfile.lock")
    else { return [] }
    let section = lock.split(separator: "\n\n").first { $0.hasPrefix("GEM\n") } ?? ""
    let files = FileManager.default
    let folders =
      [Launchers.gems(of: kind.line(of: program), in: locations)]
      + [
        program.directory.appending(path: "lib/ruby/gems"),
        site.folder.appending(path: "vendor/bundle/ruby"),
      ].flatMap { parent in
        ((try? files.contentsOfDirectory(atPath: parent.path)) ?? [])
          .map { parent.appending(path: $0) }
      }
    let installed = folders.flatMap {
      (try? files.contentsOfDirectory(atPath: $0.appending(path: "gems").path)) ?? []
    }
    let elsewhere = (read("Gemfile") ?? "").split(whereSeparator: \.isNewline)
      .filter { $0.contains("platform") }
    let missing = section.matches(of: /\n {4}([^ ]+) \(([^-)]+)[^)]*\)/).filter { gem in
      let name = "\(gem.1)-\(gem.2)"
      return !installed.contains { $0 == name || $0.hasPrefix("\(name)-") }
        && !elsewhere.contains { $0.contains("\"\(gem.1)\"") || $0.contains("'\(gem.1)'") }
    }.map { String($0.1) }
    let names = missing.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
    guard !names.isEmpty else { return [] }
    return [
      Finding(
        "packages",
        "Gems of Gemfile.lock are not installed: \(names.prefix(5).joined(separator: ", "))"
          + (names.count > 5 ? " and \(names.count - 5) more" : ""),
        "site_setup", ["name": site.name])
    ]
  }

  // note: only for what the app runs itself: a site of files needs no language.
  private func missingLanguages(of site: Site, isPHP: Bool, packages: String) -> [Finding] {
    if isPHP || site.php != nil, !phpLines.contains(site.php ?? phpLines.first ?? "") {
      return [
        Finding(
          "language", "PHP \(site.php ?? "") is not installed".replacing("  ", with: " "),
          "install", site.php.map { ["name": "php", "line": $0] } ?? ["name": "php"])
      ]
    }
    let files = FileManager.default
    let has = { (path: String) in files.fileExists(atPath: site.folder.appending(path: path).path) }
    let ofMark = Self.languageOfMark[site.mark]
    let isRun = (site.commands ?? []).contains(where: \.isOn) && !has(".venv")
    let wanted =
      (has("package.json") && packages != "bun" ? ["node"] : [])
      + (has("package.json") && packages != "npm" ? [packages] : [])
      + (isRun ? [ofMark].compactMap(\.self) : [])
    let kinds = [ServiceKind.node] + ServiceKind.runtimes.map(\.kind)
    return wanted.compactMap { id in kinds.first { $0.id == id } }
      .filter { $0.installed(in: locations).isEmpty }
      .map { Finding("language", "\($0.name) is not installed", "install", ["name": $0.id]) }
  }

  private func versionOfPHP(
    askedFor range: String?, by site: Site, on line: String
  ) -> [Finding] {
    let fits = { (version: String) in range.flatMap { VersionRange.allows(version, by: $0) } }
    guard let range, fits(phpVersions[line] ?? line) == false else { return [] }
    let problem = "composer.json asks for PHP \(range), and the site has PHP \(line)"
    if let other = phpLines.first(where: { fits(phpVersions[$0] ?? $0) == true }) {
      return [Finding("phpVersion", problem, "use_php", ["line": other, "site": site.name])]
    }
    let offered = offers.filter { $0.kind == .php && fits($0.entry.version) == true }
    guard let offer = offered.first(where: { extensionNote(of: $0) == nil }) ?? offered.first else {
      return [Finding("phpVersion", "\(problem); no version on the list meets it")]
    }
    return [
      Finding(
        "phpVersion", problem, "install",
        ["name": "php", "line": offer.kind.line(ofVersion: offer.entry.version)])
    ]
  }

  private func versionsOfNode(askedBy site: Site) -> [Finding] {
    guard !nodeVersions.isEmpty else { return [] }
    let read = { (file: String) in
      try? String(contentsOf: site.folder.appending(path: file), encoding: .utf8)
    }
    let named = Launchers.nodeFiles.filter { read($0) != nil }
    struct Package: Decodable { let engines: [String: String]? }
    if named.isEmpty, let text = read("package.json"),
      let range = (try? JSONDecoder().decode(Package.self, from: Data(text.utf8)))?.engines?["node"]
    {
      let fits = { (version: String) in VersionRange.allows(version, by: range, isNode: true) }
      guard nodeVersions.allSatisfy({ fits($0) == false }) else { return [] }
      let problem = "package.json asks for Node.js \(range), which no installed version meets"
      let offer = offers.first { $0.kind == .node && fits($0.entry.version) == true }
      return [
        offer.map {
          Finding(
            "language", problem, "install",
            ["name": "node", "line": $0.kind.line(ofVersion: $0.entry.version)])
        } ?? Finding("language", problem)
      ]
    }
    return named.compactMap { file in
      guard let text = read(file), Launchers.nodeLine(askedBy: text, in: locations) == nil else {
        return nil
      }
      let asked = Launchers.asked(by: text) ?? "no version"
      let number = String(asked.drop { $0 == "v" }.prefix { $0.isNumber })
      return missing(
        .node, number.isEmpty ? asked : "Node.js \(number)", askedBy: file,
        line: linesOffered(of: .node).first { $0 == number })
    }
  }

  private func linesOffered(of kind: ServiceKind) -> [String] {
    listed.filter { $0.kind == kind }.map { kind.line(ofVersion: $0.entry.version) }
  }

  private func missing(
    _ kind: ServiceKind, _ asked: String, askedBy file: String, line: String?
  ) -> Finding {
    let problem = "\(file) asks for \(asked), which is not installed"
    return line.map {
      Finding("language", problem, "install", ["name": kind.id, "line": $0])
    }
      ?? Finding(
        "language",
        "\(problem) and not offered. Write another version into \(file); offered: "
          + Self.list(linesOffered(of: kind)))
  }

  // note: a folder with a .venv runs the Python in it, whatever .python-version says.
  private func versionsOfLanguages(askedBy site: Site) -> [Finding] {
    Launchers.versionFiles.compactMap { kind, file in
      let place = site.folder.appending(path: file)
      let venv = site.folder.appending(path: ".venv").path
      guard let text = try? String(contentsOf: place, encoding: .utf8),
        let number = Launchers.number(askedBy: text, of: kind),
        kind != .python || !FileManager.default.fileExists(atPath: venv)
      else { return nil }
      let have = kind == .php ? phpLines : kind.installed(in: locations).map(kind.line)
      guard let line = Launchers.line(askedBy: text, of: kind, among: have) else {
        return missing(
          kind, "\(kind.name) \(number)", askedBy: file,
          line: Launchers.line(askedBy: text, of: kind, among: linesOffered(of: kind)))
      }
      guard kind == .php, let served = site.php, served != line else { return nil }
      return Finding(
        "phpVersion", "\(file) asks for PHP \(number), and the site has PHP \(served)", "use_php",
        ["line": line, "site": site.name])
    }
  }

  private func silentPorts(namedBy site: Site) -> [Finding] {
    let own = Set(services.flatMap { [$0.port, $0.kind.otherPort(for: $0.port)] } + [site.proxy])
    return Connections.portsHere(namedBy: site).sorted { $0.key < $1.key }
      .filter { !own.contains($0.value) && !somethingListens(on: $0.value) }
      .map { key, port in
        Finding(
          "port",
          ".env names port \(port) in \(key), where nothing listens and no service of "
            + "\(appName) is. The right values", "connections", ["name": site.name])
      }
  }

  // note: the four steps as measured on 2026-12-24 with Swoole; a step that is done is left out.
  private func stepsToOctane(for site: Site, isInstalled: Bool) -> [Finding] {
    guard let line = site.php ?? phpLines.first else { return [] }
    let asked = Connections.values(inEnvOf: site.folder).merging(site.environment ?? [:]) { $1 }
    let others = ["frankenphp": "FrankenPHP", "roadrunner": "RoadRunner"]
    if let server = asked["OCTANE_SERVER"].flatMap({ others[$0] }) {
      return [
        Finding(
          "octane",
          "OCTANE_SERVER in .env asks for \(server), which is not offered here, and PHP-FPM serves "
            + "the site. Octane runs here on Swoole: with OCTANE_SERVER=swoole this check gives "
            + "its steps")
      ]
    }
    guard extensions(ofPHP: line).contains("swoole") else {
      let adds = updates.contains {
        $0.kind == .php && ServiceKind.php.line(ofVersion: $0.installed) == line
          && $0.adds.contains("swoole")
      }
      if adds {
        return [
          Finding(
            "octane",
            "composer.json has laravel/octane and PHP-FPM serves the site; Octane's server Swoole "
              + "comes with the newer build of PHP \(line). The person updates it",
            run: "\(appName.lowercased()) update php \(line)")
        ]
      }
      let other = phpLines.first { extensions(ofPHP: $0).contains("swoole") }
      let problem =
        "composer.json has laravel/octane and PHP-FPM serves the site; Octane's server Swoole is "
        + "not made for PHP \(line)"
      return [
        other.map { Finding("octane", problem, "use_php", ["line": $0, "site": site.name]) }
          ?? Finding("octane", problem)
      ]
    }
    let port = String(site.proxy ?? nextAppPort())
    let serve = "php artisan octane:start --server=swoole --host=127.0.0.1 --port=\(port)"
    let steps = [
      (
        isOn("swoole", ofPHP: line),
        Finding(
          "octane",
          "composer.json has laravel/octane and PHP-FPM serves the site. To serve it with Octane, "
            + "step 1 of 4, switch Swoole on",
          "php_extensions", ["action": "on", "extension": "swoole", "line": line])
      ),
      (
        isInstalled,
        Finding(
          "octane", "Octane, step 2 of 4, in the project's folder",
          run: "php artisan octane:install --server=swoole")
      ),
      (
        site.proxy != nil,
        Finding(
          "octane", "Octane, step 3 of 4, a port of its own", "site_set",
          ["name": site.name, "setting": "port", "value": port])
      ),
      (
        false,
        Finding(
          "octane", "Octane, step 4 of 4, its server", "site_commands",
          ["name": site.name, "action": "add", "command_name": "Server", "command": serve])
      ),
    ]
    return steps.filter { !$0.0 }.map(\.1)
  }

  static let kindsOfFindings = [
    "command", "status", "language", "phpVersion", "extension", "artisan", "env", "packages",
    "key", "service", "database", "port", "advice", "octane", "queue", "scheduler", "address",
    "debug",
  ]

  // note: what a site needs and lacks, each line with the command that fixes it, in the
  // order to run them. Only files are read (composer.json, package.json, the version files,
  // .env); nothing of the project is run, and what it says elsewhere is not seen.
  func siteCheck(_ words: [String]) async -> ControlReply {
    let parts = Self.parts(of: ["site", "check"] + words)
    let entry = parts.words.dropFirst(2).first
    let (ignored, heeded) = (parts.values["--ignore"], parts.values["--heed"])
    for kind in [ignored, heeded].compactMap(\.self) where !Self.kindsOfFindings.contains(kind) {
      return ControlReply(
        status: 64,
        text: "Not a kind of finding: \(kind). Kinds: \(Self.list(Self.kindsOfFindings))")
    }
    guard let named = site(named: entry) else { return noSuchSite() }
    if ignored != nil || heeded != nil {
      let kept = Set(named.setAside ?? []).union([ignored].compactMap(\.self))
        .subtracting([heeded].compactMap(\.self))
      clearSiteFailure()
      await change(named.name) { $0.setAside = kept.isEmpty ? nil : kept.sorted() }
      if let siteFailure { return ControlReply(status: 1, text: siteFailure) }
    }
    guard let site = site(named: named.name) else { return noSuchSite() }
    let aside = site.setAside ?? []
    let files = FileManager.default
    let has = { (path: String) in files.fileExists(atPath: site.folder.appending(path: path).path) }
    var found: [Finding] = []
    let ended = needs(of: site).compactMap { need in
      if case .command(let command) = need { command.name } else { nil }
    }
    found += ended.map {
      Finding(
        "command", "\($0) stopped by itself; its log says why. To start it again", "restart",
        ["name": site.name])
    }
    let status = statusNow(of: site)
    if status.level == .attention, ended.isEmpty {
      let problem = "\(site.address): \(status.text)"
      found.append(
        status == self.status(of: site)
          ? Finding("status", problem) : Finding("status", problem, "logs", ["name": site.name]))
    }
    let read = { (file: String) in try? Data(contentsOf: site.folder.appending(path: file)) }
    let composer = read("composer.json").flatMap {
      try? JSONSerialization.jsonObject(with: $0) as? [String: Any]
    }
    let required = composer?["require"] as? [String: String] ?? [:]
    let needed = (composer?["require-dev"] as? [String: String] ?? [:]).merging(required) { $1 }
    let manager = ProjectSetup.packageManager(of: site.folder)
    let ofFiles = versionsOfLanguages(askedBy: site)
    found += missingLanguages(of: site, isPHP: composer != nil, packages: manager.name)
      .filter { missing in
        !ofFiles.contains {
          $0.tool == "install" && $0.arguments["name"] == missing.arguments["name"]
        }
      }
    if let line = site.php ?? phpLines.first, phpLines.contains(line), composer != nil {
      let ofRange = versionOfPHP(askedFor: required["php"], by: site, on: line)
      found += ofRange + ofFiles.filter { ofRange.isEmpty || $0.kind != "phpVersion" }
      let loaded = await modules(ofPHP: line)
      let switchable = switchable(ofPHP: line)
      for key in needed.keys.sorted() where key.hasPrefix("ext-") {
        let asked = String(key.lowercased().dropFirst(4))
        let ext = asked == "zend-opcache" ? "opcache" : asked
        if switchable.contains(ext), !isOn(ext, ofPHP: line) {
          found.append(
            Finding(
              "extension",
              "\(ext) is switched off for \(ext == "xdebug" ? "every PHP version" : "PHP \(line)")",
              "php_extensions",
              ["action": "on", "extension": ext].merging(ext == "xdebug" ? [:] : ["line": line]) {
                $1
              }))
        } else if !loaded.contains(ext), !switchable.contains(ext) {
          found.append(
            Finding(
              "extension", "\(ext) is asked for by composer.json and is not made for PHP \(line)",
              "features", ["area": "not-offered"]))
        }
      }
    } else {
      found += ofFiles
    }
    found += versionsOfNode(askedBy: site)
    if composer?["type"] as? String != "library", required["laravel/framework"] != nil,
      read("artisan").map({ $0.allSatisfy { $0 <= 32 } }) != false
    {
      let state = has("artisan") ? "an empty artisan" : "no artisan"
      found.append(
        Finding(
          "artisan",
          "There is \(state) beside a composer.json with laravel/framework, so no php artisan "
            + "command works",
          run: has(".git")
            ? "git -C \"\(site.folder.path)\" checkout -- artisan"
            : "copy the file artisan from a new Laravel project"))
    }
    let lacking = [
      "cp .env.example .env": ("env", "There is no .env beside .env.example"),
      "composer install": ("packages", "The packages are not installed"),
      "php artisan key:generate": ("key", "APP_KEY in .env is empty"),
      "\(manager.name) install": (
        "packages",
        "The Node packages are not installed (\(manager.lockFile ?? "package.json"): "
          + "\(manager.name) install)"
      ),
      ".venv/bin/pip install -r requirements.txt": (
        "packages", "There is no .venv with the packages of requirements.txt"
      ),
      "mix deps.get": ("packages", "The Elixir packages are not fetched"),
    ]
    for step in setupSteps(for: site) {
      guard let (kind, problem) = lacking[step.command], kind != "key" || has(".env") else {
        continue
      }
      found.append(Finding(kind, problem, "site_setup", ["name": site.name]))
    }
    found += missingGems(of: site)
    for use in uses(of: site) where use.service?.isRunning != true {
      let parts = use.id.split(separator: "-", maxSplits: 1).map(String.init)
      var finding =
        use.service.map {
          Finding(
            "service", "\($0.title) is stopped (\(use.reason))", "start", ["name": site.name])
        }
        ?? Finding(
          "service", "\(title(ofUse: use.id)) is not installed (\(use.reason))", "install",
          parts.count == 2 ? ["name": parts[0], "line": parts[1]] : ["name": use.id])
      finding.service = use.id
      found.append(finding)
    }
    if let named = databaseInEnv(of: site), let server = named.server, server.isRunning {
      await server.refreshDatabases()
      if server.databaseFailure == nil, !server.databases.contains(named.name),
        Database.isValidName(named.name)
      {
        found.append(
          Finding(
            "database",
            ".env names the database \(named.name), which \(server.title) does not have",
            "database_create", ["name": named.name, "server": server.id]))
      }
    }
    found += silentPorts(namedBy: site)
    let values = Connections.values(inEnvOf: site.folder).merging(site.environment ?? [:]) { $1 }
    let sqlite =
      values["DB_DATABASE"] ?? site.folder.appending(path: "database/database.sqlite").path
    if has("artisan"), values["DB_CONNECTION"] == "sqlite", sqlite.hasPrefix("/"),
      !files.fileExists(atPath: sqlite)
    {
      found.append(
        Finding(
          "database", "The SQLite file of .env is not there; php artisan migrate fills it",
          run: "touch \"\(sqlite)\""))
    }
    if site.proxy != nil, let advice = site.advice { found.append(Finding("advice", advice)) }
    let runs = { (word: String) in
      (site.commands ?? []).contains { $0.isOn && $0.command.contains(word) }
    }
    if required["laravel/octane"] != nil, !runs("octane:") {
      found += stepsToOctane(for: site, isInstalled: has("config/octane.php"))
    }
    let add = { (kind: String, problem: String, name: String, command: String) in
      found.append(
        Finding(
          kind, problem, "site_commands",
          ["name": site.name, "action": "add", "command_name": name, "command": command]))
    }
    if has("artisan") {
      let queue = values["QUEUE_CONNECTION"] ?? "sync"
      if let worker = queueWorker(for: site), worker.name == "Horizon" || queue != "sync" {
        let problem =
          worker.name == "Horizon"
          ? "The project uses Horizon, which does not run"
          : "The queue is \(queue) and no worker runs (add the project's own queue names to the "
            + "command, if it has any: --queue=high,default)"
        add("queue", problem, worker.name, worker.command)
      }
      if definesSchedule(site), !runs("schedule:") {
        add(
          "scheduler",
          "No scheduler runs. This command starts the project's scheduled tasks on this Mac",
          Self.scheduler.name, Self.scheduler.command)
      }
    }
    if let url = values["APP_URL"], let host = URL(string: url)?.host(),
      !site.names.contains(host)
    {
      found.append(
        Finding("address", "APP_URL is \(url); the site answers at \(site.address)"))
    }
    if site.isShared || publicLinks[site.name] != nil, values["APP_DEBUG"] == "true" {
      found.append(
        Finding(
          "debug",
          "The site is open to others with APP_DEBUG=true: error pages show code and values. "
            + "Stop sharing on the site's page, or set APP_DEBUG=false"))
    }
    found.removeAll { aside.contains($0.kind) }
    let kinds = Self.kindsOfFindings.filter { kind in found.contains { $0.kind == kind } }
    let ignore = way(
      "site_set", ["name": site.name, "setting": "ignore", "value": "<kind>"])
    let lines =
      (found.isEmpty
        ? ["Nothing is missing."]
        : found.map(\.line)
          + ["To set one aside (\(kinds.joined(separator: ", "))): \(ignore)"])
      + (aside.isEmpty ? [] : ["Set aside: \(aside.joined(separator: ", "))"])
    return ControlReply(
      text: lines.joined(separator: "\n"),
      json: Self.json([
        "site": site.name, "address": site.address, "folder": site.folder.path,
        "findings": found.map(\.object), "setAside": aside,
      ]))
  }

  static let notOffered = [
    "FrankenPHP, RoadRunner as programs: Laravel Octane fetches its own; a PHP site with a "
      + "server of its own gets a command (site commands) and a port (site port)",
    "A php-fpm pool per site: the sites of one PHP version share a pool and OPcache",
    "PHP extensions that php ext does not list: not built; pecl and phpize are not included",
    "Brotli: text responses are compressed with gzip",
    "Cache headers on static files: a project's own .htaccess (mod_expires and mod_headers "
      + "are loaded)",
    "Image optimizers, ffmpeg, Ghostscript: Homebrew",
    "A password for the database's root user: the servers answer this Mac only",
    "Restoring a backup by command: the window, the server's page, Backups (db backups lists "
      + "them)",
    "Sharing a site on the local network and a public link: the person, on the site's page",
    "Removing a site or a program: the person, with site remove, remove, or in the window",
  ]

  // note: made from the same lists the window shows, so a new setting, framework or
  // extension is here without a second place to write it.
  func features(_ area: String?) async -> ControlReply {
    let name = appName.lowercased()
    var parts: [(id: String, lines: [String], object: Any)] = []
    let frameworks = SiteTemplate.allCases.map(\.word)
    let ofSites = [
      ("New project", ["site new <framework> <name>"]),
      ("Existing folder", ["site add <folder> [name]"]),
      ("Project from Git", ["site clone <address> [name]"]),
      ("PHP version", ["use php <line> [--site site]"]),
      ("Web server", ["use apache|nginx [site]"]),
      (
        "What serves it, and own server's port",
        ["site type <site> [php|files|app]", "site port <site> [port|none]"]
      ),
      ("Public folder", ["site web-root <site> [folder|none]"]),
      ("More addresses", ["site addresses <site> [addresses|none]"]),
      (
        "Slowest addresses, and the database queries of the next requests",
        ["site queries <site> [on|off]"]
      ),
      ("Start when \(appName) opens", ["site at-open <site> [on|off]"]),
      ("Sleep when unused", ["site sleeps <site> [on|off]"]),
      ("Own values for PHP and commands", ["site env <site> [KEY=VALUE]"]),
      (
        "Connection values for .env",
        ["connections <service|site> [database]", "site write-env <site> [service [database]]"]
      ), ("Services its Start starts", ["site uses <site> [add|remove <service>]"]),
      (
        "Queue worker, scheduler, any command kept running (starts at once on a started site)",
        ["site commands <site> [add <name> <command>]"]
      ), ("Packages and build of a cloned project", ["site setup <site>"]),
      (
        "Logs: web server, PHP errors, Laravel's log, commands",
        ["logs <site> [--lines n] [--filter text]"]
      ),
    ]
    let after = [
      "New project": "\t\(frameworks.joined(separator: ", "))",
      "PHP version": "\t\(phpLines.joined(separator: ", "))",
    ]
    parts.append(
      (
        "sites",
        ["Sites (\(sites.count))\t\(name) status | site info <site> | site check <site>"]
          + ofSites.map { what, commands in
            "  \(what)\t\(name) \(commands.joined(separator: " | "))\(after[what] ?? "")"
          } + ["  Share on the local network, Public link\tthe window, the site's page"],
        [
          "count": sites.count, "frameworks": frameworks,
          "settings": ofSites.map { what, commands in
            ["what": what, "commands": commands.map { "\(name) \($0)" }] as [String: Any]
          },
        ]
      ))
    for service in services {
      let commands =
        (service.database == nil
          ? [] : ["db list", "db create <name>", "db backup <name>", "db backups"])
        + (service.kind == .mailpit ? ["mail list", "mail show <id|latest>"] : [])
        + (hasConnection(service) ? ["connections \(service.id)"] : []) + ["logs \(service.id)"]
      var object: [String: Any] = [
        "id": service.id, "title": service.title, "status": service.status, "port": service.port,
        "commands": commands.map { "\(name) \($0)" },
        "settings": settings(of: service).map {
          ["name": $0.name, "value": $0.value, "choices": $0.choices, "command": $0.command]
            as [String: Any]
        },
      ]
      object["settingsFile"] =
        service.kind.extraSettings(of: service.program, in: locations)?.path
      parts.append(
        (
          service.id,
          ["\(service.id)\t\(service.title)\t\(service.status)\tport \(service.port)"]
            + settingLines(of: service).map { "  \($0)" }
            + (service.database == nil
              ? []
              : [
                "  Databases\t\(name) db list | db create <name> | db backup <name> | db backups"
              ])
            + (service.kind == .mailpit
              ? ["  Caught mail\t\(name) mail list | mail show <id|latest>"] : [])
            + (hasConnection(service)
              ? ["  Host, port, user, password, .env\t\(name) connections \(service.id)"] : [])
            + ["  Log\t\(name) logs \(service.id)"],
          object
        ))
    }
    var php: [String] = []
    var lines: [[String: Any]] = []
    for line in phpLines {
      let switchable = switchable(ofPHP: line)
      let builtIn = await modules(ofPHP: line).subtracting(switchable).sorted()
      let formats = await formats(ofPHP: line)
      let ofImages = [("gd", "GD"), ("imagick", "Imagick")].compactMap { id, name in
        formats[id].map { does in
          let (reads, writes) = (does["reads"] ?? [], does["writes"] ?? [])
          return reads == writes
            ? "\(name) reads and writes \(reads.joined(separator: ", "))"
            : "\(name) reads \(reads.joined(separator: ", ")) and writes "
              + writes.joined(separator: ", ")
        }
      }
      php += [
        "PHP \(line)\t\(phpVersions[line] ?? "")\t\(name) php ext \(line)",
        "  Switched on\t" + switchable.filter { isOn($0, ofPHP: line) }.joined(separator: ", "),
        "  Switched off\t" + switchable.filter { !isOn($0, ofPHP: line) }.joined(separator: ", ")
          + "\t\(name) php ext on <name> \(line) (used from the next request; the sites' commands "
          + "start again by themselves)",
        "  Built in\t\(builtIn.joined(separator: ", "))",
        "  Image formats\t" + ofImages.joined(separator: "; "),
        "  Your own php.ini lines\t\(name) php ini \(line) [key [value]]",
        "  Errors of Terminal and commands\t\(name) logs php-\(line)",
      ]
      lines.append([
        "line": line, "version": phpVersions[line] ?? line, "builtIn": builtIn,
        "on": switchable.filter { isOn($0, ofPHP: line) },
        "off": switchable.filter { !isOn($0, ofPHP: line) },
        "patternJIT": !PHP.linesWithoutPatternJIT.contains(line),
        "imageFormats": formats,
        "commands": ["php ext on|off <name> \(line)", "php ini \(line) [key [value]]"].map {
          "\(name) \($0)"
        } + ["\(name) logs php-\(line)"],
      ])
      if PHP.linesWithoutPatternJIT.contains(line) {
        php.append(
          "  JIT of regular expressions\toff: PHP's own copy of PCRE2 can crash with it on Apple "
            + "silicon\t\(name) php ini \(line) pcre.jit 1 (switches it on)")
      }
    }
    php += [
      "  For every version\tmemory \(phpOptions.memoryMegabytes) MB, upload "
        + "\(phpOptions.uploadMegabytes) MB, longest request "
        + "\(phpOptions.longestRequestSeconds) s\t\(name) php limits [setting value]"
    ]
    parts.append(
      (
        "php", php,
        [
          "lines": lines, "memoryMegabytes": phpOptions.memoryMegabytes,
          "uploadMegabytes": phpOptions.uploadMegabytes,
          "longestRequestSeconds": phpOptions.longestRequestSeconds,
        ]
      ))
    let ofPHP = phpLines.map { ["name": "php", "version": phpVersions[$0] ?? $0] }
    let languages = ofPHP + installedLanguages
    let tools = toolPrograms.keys.sorted().map { "\($0).local" }
    let terminal =
      "php, composer, node, npm, mysql, psql and the others, each also with its version "
      + "(php8.4); a plain one follows the folder's site"
    let offered = offers.map { ($0.kind.id, $0.kind.line(ofVersion: $0.entry.version), $0.entry) }
    let versions = languages.map { "\($0["name"] ?? "") \($0["version"] ?? "")" }
    parts.append(("languages", ["Languages\t\(Self.list(versions))"], languages))
    parts.append(("tools", ["Tools\t\(Self.list(tools))"], tools))
    parts.append(
      (
        "programs",
        [
          "Offered, not installed\t\(name) install <name> [line]\t"
            + offered.map { "\($0.0) \($0.1)" }.joined(separator: ", "),
          "Installed, with a newer version (\(updates.count))\t\(name) updates",
          "Commands in Terminal\t\(terminal)",
        ],
        [
          "commandsInTerminal": terminal, "updates": updates.count,
          "offered": offered.map { ["name": $0.0, "line": $0.1, "version": $0.2.version] },
        ]
      ))
    parts.append(
      (
        "not-offered", ["Not offered"] + Self.notOffered.map { "  \($0)" }, Self.notOffered
      ))
    let wanted = area?.lowercased()
    let chosen = wanted.map { wanted in
      parts.filter { $0.id == wanted || ($0.id.hasPrefix("\(wanted)-") && wanted != "not") }
    }
    guard let chosen, chosen.isEmpty else {
      let told = chosen ?? parts
      let own = Set(services.map(\.id))
      var object = Dictionary(
        uniqueKeysWithValues: told.filter { !own.contains($0.id) }.map {
          ($0.id == "not-offered" ? "notOffered" : $0.id, $0.object)
        })
      let ofServices = told.filter { own.contains($0.id) }.map(\.object)
      if !ofServices.isEmpty { object["services"] = ofServices }
      return ControlReply(
        text: told.flatMap(\.lines).joined(separator: "\n"), json: Self.json(object))
    }
    return ControlReply(
      status: 1, text: "No such part. Parts: \(parts.map(\.id).joined(separator: ", "))")
  }

  func hasNote(for site: Site) -> Bool {
    AgentSkill.hasNote(marked: appName.lowercased(), in: site.folder)
  }

  func setNote(_ isOn: Bool, for site: Site) {
    let served =
      [site.php.map { "PHP \($0)" }, site.proxy.map { "its own server on port \($0)" }]
      .compactMap(\.self) + (site.proxy == nil ? [site.usesNginx ? "nginx" : "Apache"] : [])
    let note = AgentSkill.note(
      app: appName, command: appName.lowercased(), bin: launcherFolder.path, site: site.name,
      address: address(of: site)?.absoluteString ?? "https://\(site.address)",
      served: served.joined(separator: ", "))
    do {
      try AgentSkill.write(isOn ? note : nil, marked: appName.lowercased(), in: site.folder)
    } catch {
      siteFailure = error.localizedDescription
    }
  }

  func siteNote(_ words: [String]) -> ControlReply {
    guard let site = site(named: words.first) else { return noSuchSite() }
    guard words.count == 1 || words.dropFirst() == ["remove"] else {
      return ControlReply(status: 64, text: Self.form("site note"))
    }
    clearSiteFailure()
    setNote(words.count == 1, for: site)
    let file = AgentSkill.noteFile(in: site.folder).path
    return ControlReply(
      status: siteFailure == nil ? 0 : 1,
      text: siteFailure ?? (words.count == 1 ? "Written: \(file)" : "Taken out: \(file)"))
  }

  static func word(ofAgent title: String) -> String {
    title.lowercased().split { !$0.isASCII || !($0.isLetter || $0.isNumber) }
      .joined(separator: "-")
  }

  func connect(_ wanted: String?) async -> ControlReply {
    let agents = agentConnections
    guard let wanted else {
      var lines: [String] = []
      for agent in agents {
        let state = await isConnected(agent) ? "connected" : "not connected"
        lines.append("\(Self.word(ofAgent: agent.title))\t\(state)\t\(agent.title)")
      }
      return ControlReply(
        text: lines.isEmpty ? "No AI agent was found on this Mac." : lines.joined(separator: "\n"))
    }
    let word = Self.word(ofAgent:)
    guard let agent = agents.first(where: { word($0.title) == word(wanted) }) else {
      return ControlReply(
        status: 1, text: "No such agent. Found: \(Self.list(agents.map { word($0.title) }))")
    }
    if let failure = await setConnected(true, agent) {
      return ControlReply(status: 1, text: failure)
    }
    return ControlReply(text: "\(agent.title)\tconnected")
  }
}
