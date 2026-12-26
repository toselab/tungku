import Core
import Foundation

extension AppModel {
  static func type(of site: Site) -> String {
    site.proxy != nil ? "app" : site.php != nil ? "php" : "files"
  }

  static func addresses(in entry: String) -> [String] {
    entry.split { ", ،，、".contains($0) }.map {
      $0.hasSuffix(".local") ? String($0) : "\($0).local"
    }
  }

  func branch(named entry: String, from folder: String) -> (site: Site, branch: Site)? {
    let host = Self.host(in: entry)
    let place = Self.place(named: entry, from: folder)
    let path = { (folder: URL) in folder.resolvingSymlinksInPath().path + "/" }
    for site in sites {
      for branch in branches(of: site) {
        let holds = place.map {
          $0.isPath
            ? path($0.folder).hasPrefix(path(branch.folder))
            : path($0.folder) == path(branch.folder)
        }
        if host == branch.address || entry == branch.name || holds == true { return (site, branch) }
      }
    }
    return nil
  }

  func hasNoSettings(_ found: (site: Site, branch: Site)) -> ControlReply {
    ControlReply(
      status: 1,
      text: "\(found.branch.folder.path) is a git worktree of \(found.site.name), served at "
        + "\(address(of: found.branch)?.absoluteString ?? found.branch.address). It has no "
        + "settings of its own and starts and stops with \(found.site.name): name that site.")
  }

  func branchInfo(_ found: (site: Site, branch: Site)) -> ControlReply {
    let (site, branch) = found
    let (status, url) = (statusNow(of: site), address(of: branch)?.absoluteString ?? branch.address)
    var row = object(of: site)
    row.merge([
      "name": branch.name, "title": branch.label, "names": [branch.address], "address": url,
      "folder": branch.folder.path, "branchOf": site.name, "branches": [Any](),
      "commands": [Any](), "startsAtOpen": false,
    ]) { $1 }
    let rows = [
      ["name", branch.name], ["branch of", site.name], ["branch", branch.label], ["address", url],
      ["folder", branch.folder.path], ["web root", branch.webRoot ?? ""],
      ["php", branch.php ?? ""], ["status", status.text],
      ["settings", "those of \(site.name): \(way("site_info", ["name": site.name]))"],
    ]
    return ControlReply(text: rows.map(Self.row).joined(separator: "\n"), json: Self.json(row))
  }

  func siteSetting(_ word: String, _ rest: [String]) async -> ControlReply {
    guard let site = site(named: rest.first) else { return noSuchSite() }
    let read = { (site: Site) in
      switch word {
      case "type": Self.type(of: site)
      case "web-root": site.webRoot ?? "none"
      default: site.extraNames.isEmpty ? "none" : site.extraNames.joined(separator: ", ")
      }
    }
    guard let entry = rest.dropFirst().first else { return ControlReply(text: read(site)) }
    let isNone = entry == "none"
    guard word == "type" || !Self.addresses(in: entry).isEmpty else {
      return ControlReply(
        status: 64,
        text: "Say \(word == "web-root" ? "a folder inside the site" : "one address or more"), "
          + "or none: \(Self.form("site \(word)"))")
    }
    var line: String?
    switch word {
    case "type":
      guard ["php", "files", "app"].contains(entry) else {
        return ControlReply(
          status: 64, text: "Say php, files or app: \(Self.form("site type"))")
      }
      line = phpLine(suggestion(for: site.folder).php) ?? phpLines.first
      if entry == "php", line == nil { return noSuchPHP(nil) }
    case "web-root":
      var changed = site
      changed.webRoot = isNone ? nil : entry
      if let problem = changed.problem { return ControlReply(status: 1, text: problem) }
    default: break
    }
    let port = site.proxy ?? nextAppPort()
    clearSiteFailure()
    await change(site.name) { site in
      switch word {
      case "type":
        site.php = entry == "php" ? site.php ?? line : nil
        site.setServerPort(entry == "app" ? port : nil)
        if entry == "app" {
          site.environment = ["PORT": "\(port)"].merging(site.environment ?? [:]) { $1 }
        }
      case "web-root": site.webRoot = isNone ? nil : entry
      default: site.extraNames = isNone ? [] : Self.addresses(in: entry)
      }
    }
    if let siteFailure { return ControlReply(status: 1, text: siteFailure) }
    let saved = self.site(named: site.name) ?? site
    let running = (saved.commands ?? []).filter(\.isOn)
    var next: [String] = []
    if word == "type", entry == "app" {
      next.append("port\t\(port)\tin PORT for the site's commands")
      if running.isEmpty {
        next.append(
          "Next: "
            + way(
              "site_commands",
              [
                "name": site.name, "action": "add", "command_name": "Server",
                "command": "<command>",
              ]))
      }
    } else if word == "type", !running.isEmpty {
      next.append(
        "Still running beside it: \(Self.list(running.map(\.name))). To stop one: "
          + way(
            "site_commands",
            ["name": site.name, "action": "off", "command_name": running[0].name]))
    }
    return ControlReply(text: ([read(saved)] + next).joined(separator: "\n"))
  }

  private static func milliseconds(_ time: Duration) -> Double {
    ((time / .milliseconds(1)) * 10).rounded() / 10
  }

  private func reasonNotToRecord(_ site: Site) -> String? {
    if canRecord(site) { return nil }
    if site.proxy != nil { return "the site has a server of its own" }
    if site.usesNginx { return "nginx serves the site" }
    guard let line = site.php else { return "the site has no PHP" }
    return "PHP \(line) here has no Xdebug"
  }

  // note: an answer holds at most 500 statements, each cut at 500 characters.
  func siteQueries(_ rest: [String]) async -> ControlReply {
    guard let site = site(named: rest.first) else { return noSuchSite() }
    let reason = reasonNotToRecord(site)
    switch rest.dropFirst().first {
    case nil: await collectRequests()
    case "on":
      if let reason {
        return ControlReply(
          status: 1,
          text: "Queries are recorded for a PHP site behind Apache only: \(reason). The slowest "
            + "addresses: \(way("site_queries", ["name": site.name]))")
      }
      if !records(site) {
        setRecords(site, true)
        try? await web?.apply()
        recordingEnds[site.name] = Task {
          try? await Task.sleep(for: recordingLimit)
          guard !Task.isCancelled else { return }
          recordingEnds[site.name] = nil
          await collectRequests()
          setRecords(site, false, keeping: true)
        }
      }
    case "off":
      await collectRequests()
      if records(site) { setRecords(site, false, keeping: true) }
      try? await web?.apply()
    default:
      return ControlReply(status: 64, text: "Say on or off: \(Self.form("site queries"))")
    }
    let found = await slowestRequests(of: site)
    let recorded = Array((recordedRequests[site.name] ?? []).reversed())
    let isOn = records(site)
    let time = { (time: Duration) in "\(Self.milliseconds(time)) ms" }
    var (room, isCut) = (500, false)
    let kept = recorded.map { request in
      let calls = request.calls.prefix(room)
      room -= calls.count
      isCut = isCut || calls.count < request.calls.count || calls.contains { $0.text.count > 500 }
      return calls.map { (call: $0, text: String($0.text.prefix(500))) }
    }
    let read = way("site_queries", ["name": site.name])
    var lines = ["Slowest\tamong the last \(found.requests) requests"]
    lines += found.slowest.map {
      Self.row([
        "  \($0.path)", "\(time($0.longest)) longest", "\(time($0.usual)) usual",
        "\($0.count) times",
      ])
    }
    lines.append(
      "Recording\t"
        + (isOn
          ? "on"
            + (recordingEnds[site.name] == nil
              ? "" : ", at most \(recordingLimit.components.seconds / 60) minutes")
            + ": open the slow page, then \(read)"
          : reason.map { "not possible: \($0)" }
            ?? "off: \(way("site_queries", ["name": site.name, "action": "on"]))"))
    for (request, calls) in zip(recorded, kept) {
      let queries = request.calls.count(where: \.isQuery)
      lines.append(
        Self.row([
          "\(request.method) \(request.path)", "\(request.status)", time(request.time),
          "\(queries) queries", "\(request.calls.count - queries) other calls",
        ]))
      lines += calls.map {
        Self.row([
          "  \($0.call.isQuery ? "query" : "call")", time($0.call.time), $0.call.place, $0.text,
        ])
      }
    }
    if isCut { lines.append("Cut: at most 500 statements, 500 characters of each.") }
    return ControlReply(
      text: lines.joined(separator: "\n"),
      json: Self.json([
        "site": site.name, "requests": found.requests, "recording": isOn,
        "canRecord": reason == nil, "cut": isCut,
        "slowest": found.slowest.map {
          [
            "path": $0.path, "count": $0.count,
            "longestMilliseconds": Self.milliseconds($0.longest),
            "usualMilliseconds": Self.milliseconds($0.usual),
          ] as [String: Any]
        },
        "recorded": zip(recorded, kept).map { request, calls in
          let queries = request.calls.count(where: \.isQuery)
          return [
            "method": request.method, "path": request.path, "status": request.status,
            "milliseconds": Self.milliseconds(request.time), "queries": queries,
            "calls": request.calls.count - queries,
            "statements": calls.map {
              [
                "isQuery": $0.call.isQuery, "text": $0.text,
                "milliseconds": Self.milliseconds($0.call.time), "place": $0.call.place,
              ] as [String: Any]
            },
          ] as [String: Any]
        },
      ]))
  }

  func phpLimits(_ rest: [String]) async -> ControlReply {
    let numbers:
      [(word: String, limit: WritableKeyPath<PHPOptions, Int>, unit: String, most: Int)] =
        [
          ("memory", \.memoryMegabytes, "MB", 16384), ("upload", \.uploadMegabytes, "MB", 2047),
          ("longest-request", \.longestRequestSeconds, "s", 3600),
        ]
    var earlier = ""
    if let word = rest.first {
      let entry = rest.dropFirst().first ?? ""
      if word == "errors", let isOn = ["on": true, "off": false][entry] {
        earlier = "It was \(phpOptions.showsErrors ? "on" : "off")."
        phpOptions.showsErrors = isOn
      } else if let (_, limit, unit, most) = numbers.first(where: { $0.word == word }) {
        guard let number = Int(entry), ((word == "memory" ? 64 : 1)...most).contains(number) else {
          return ControlReply(
            status: 64,
            text: "\(word) is a whole number from \(word == "memory" ? 64 : 1) to \(most), "
              + "in \(unit).")
        }
        earlier = "It was \(phpOptions[keyPath: limit]) \(unit)."
        phpOptions[keyPath: limit] = number
      } else {
        return ControlReply(
          status: 64,
          text: word == "errors"
            ? "Say on or off: \(Self.form("php limits"))" : Self.form("php limits"))
      }
      try? await web?.apply()
    }
    let ownLines = ownLimits
    let lines =
      numbers.map { "\($0.word)\t\(phpOptions[keyPath: $0.limit]) \($0.unit)" }
      + ["errors\t\(phpOptions.showsErrors ? "on" : "off")"] + (earlier.isEmpty ? [] : [earlier])
      + ownLines.map {
        "On PHP \($0.line) its own line wins: \($0.text) (line \($0.number) of \($0.file.path)). To "
          + "change it: "
          + way("php_settings", ["line": $0.line, "key": $0.key, "value": $0.limit])
      }
    return ControlReply(
      text: lines.joined(separator: "\n"),
      json: Self.json([
        "memoryMegabytes": phpOptions.memoryMegabytes,
        "uploadMegabytes": phpOptions.uploadMegabytes,
        "longestRequestSeconds": phpOptions.longestRequestSeconds,
        "showsErrors": phpOptions.showsErrors,
        "ownLines": ownLines.map {
          [
            "line": $0.line, "key": $0.key, "value": $0.value, "file": $0.file.path,
            "number": $0.number,
          ] as [String: Any]
        },
      ]))
  }

  // note: a line of a version's own php.ini that says something else than a limit, and so wins on
  // its sites; one that stands under a [PATH=…] or [HOST=…] is told like the others.
  private var ownLimits:
    [(
      line: String, key: String, value: String, text: String, number: Int, file: URL, limit: String
    )]
  {
    let upload = "\(phpOptions.uploadMegabytes)M"
    let limits = [
      ("memory_limit", "\(phpOptions.memoryMegabytes)M"), ("upload_max_filesize", upload),
      ("post_max_size", upload), ("max_execution_time", "\(phpOptions.longestRequestSeconds)"),
      ("display_errors", phpOptions.showsErrors ? "On" : "Off"),
    ]
    return phpLines.flatMap { line in
      let file = PHP.extraSettings(of: line, in: locations)
      let own = ((try? String(contentsOf: file, encoding: .utf8)) ?? "")
        .split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
      return limits.compactMap { key, limit in
        let found = own.enumerated().compactMap { index, text -> (Int, String, String)? in
          let sides = text.prefix { $0 != ";" }.split(separator: "=", maxSplits: 1)
            .map { $0.trimmingCharacters(in: ["\"", "'", " ", "\t"]) }
          return sides.count == 2 && sides[0] == key ? (index + 1, sides[1], String(text)) : nil
        }.last
        return found.flatMap { number, value, text in
          value.lowercased() == limit.lowercased()
            ? nil
            : (line, key, value, text.trimmingCharacters(in: .whitespaces), number, file, limit)
        }
      }
    }
  }

  func ports(of service: ServiceModel) -> [(name: String, port: Int)] {
    [("port", service.port)] + (service.kind == .apache ? [("https-port", httpsPort)] : [])
  }

  func setPort(_ word: String, _ entry: String?, of service: ServiceModel) async -> ControlReply {
    let isHTTPS = word == "https-port"
    let old = isHTTPS ? httpsPort : service.port
    let lowest = service.kind.lowestPort
    guard let port = entry.flatMap({ Int($0) }), (lowest...65535).contains(port) else {
      return ControlReply(status: 64, text: "A port is a whole number from \(lowest) to 65535.")
    }
    guard port != old else { return ControlReply(text: "\(service.title) has port \(port).") }
    let other = { (port: Int) in service.kind.otherPort(for: port) }
    let own = Set([service.port, other(service.port)].compactMap(\.self))
    for wanted in [port, other(port)].compactMap(\.self) where !own.contains(wanted) || isHTTPS {
      let holder = holder(ofPort: wanted)
      guard holder != nil || somethingListens(on: wanted) else { continue }
      return ControlReply(
        status: 1,
        text: "Port \(wanted) belongs to \(holder ?? "another program on this Mac"), so nothing "
          + "was changed. Free here: \(freePort(insteadOf: port, for: service.kind))")
    }
    if Caller.isAgent,
      let refusal = await refusal(toChange: service.title, "\(word): \(old) → \(port)")
    {
      return refusal
    }
    let naming = sites.filter { site in
      Connections.portsHere(namedBy: site).values.contains {
        $0 == old || (!isHTTPS && $0 == other(old))
      }
    }
    guard let changed = await setPort(port, key: isHTTPS ? "httpsPort" : nil, of: service) else {
      return ControlReply(
        status: 1, text: "\(service.title) is being changed already. Ask again in a moment.")
    }
    let now = isHTTPS ? httpsPort : changed.port
    guard now == port else {
      return ControlReply(
        status: 1, text: "\(service.title) still has port \(now): it was opened with that port.")
    }
    let outcome = await outcome(of: [changed])
    let addresses =
      changed.kind == .apache
      ? sites.map { "site\t\($0.name)\t\(address(of: $0)?.absoluteString ?? $0.address)" } : []
    let told = naming.map {
      "The .env of \($0.name) names port \(old). The right values: "
        + way("connections", ["name": $0.name])
    }
    return ControlReply(
      status: outcome.status,
      text: ([outcome.text, "\(word)\t\(port)"] + addresses + told).joined(separator: "\n"))
  }

  func cloneSite(_ rest: [String], isAgent: Bool) async -> ControlReply {
    guard let source = rest.first else {
      return ControlReply(status: 64, text: "Give the Git address: \(Self.form("site clone"))")
    }
    let last = source.split { "/:".contains($0) }.last.map(String.init) ?? ""
    let ofSource = (last.hasSuffix(".git") ? String(last.dropLast(4)) : last)
      .lowercased().replacing(/[^a-z0-9]+/, with: "-").trimmingCharacters(in: ["-"])
    let name = siteName(rest.dropFirst().first) ?? ofSource
    if let refusal = refusal(ofNewFolder: name) { return refusal }
    guard !sites.contains(where: { $0.name == name }) else {
      return ControlReply(status: 1, text: "A site named \(name) already exists.")
    }
    let folder = URL(
      filePath: defaults.string(forKey: "projectsFolder") ?? "", directoryHint: .isDirectory
    ).appending(path: name, directoryHint: .isDirectory)
    siteWork = localized("Cloning…")
    let failure = await Task.detached { () -> String? in
      do { try SiteSource.clone(source, into: folder) } catch { return error.localizedDescription }
      return nil
    }.value
    siteWork = nil
    if let failure { return ControlReply(status: 1, text: String(failure.suffix(400))) }
    let added = await addSite([folder.path, name], from: "/", isAgent: isAgent)
    guard site(named: name) != nil else {
      return ControlReply(
        status: added.status,
        text: "The project is in \(folder.path) and is not served. \(added.text)\n"
          + "To serve it: \(way("site_add", ["folder": folder.path]))")
    }
    let needs = await siteCheck([name])
    return ControlReply(
      status: added.status,
      text: [added.text, "folder\t\(folder.path)", "What it needs:", needs.text]
        .joined(separator: "\n"))
  }

  func databaseBackups(_ rest: [String]) -> ControlReply {
    let all = Backups.all(in: locations)
    let found = all.filter {
      (rest.isEmpty || $0.database == rest[0]) && (rest.count < 2 || $0.server == rest[1])
    }
    let name = appName.lowercased()
    let none =
      rest.isEmpty
      ? "No backup yet. To make one: "
        + way("database_backup", ["name": "<database>", "server": "<server>"])
      : "No backup of \(rest.joined(separator: " on ")). There are some of: "
        + Self.list(Set(all.map { "\($0.database) on \($0.server)" }).sorted())
    let lines = found.map {
      Self.row([
        $0.server, $0.database, $0.backup.date.ISO8601Format(),
        $0.backup.size.formatted(.byteCount(style: .file)), $0.backup.file.path,
      ])
    }
    return ControlReply(
      text: found.isEmpty ? none : lines.joined(separator: "\n"),
      json: Self.json([
        "backups": found.map {
          [
            "server": $0.server, "database": $0.database, "date": $0.backup.date.ISO8601Format(),
            "bytes": $0.backup.size, "file": $0.backup.file.path,
          ] as [String: Any]
        }
      ]), note: found.isEmpty ? nil : "To restore one: \(name)'s window, the server's page.")
  }

  var updatesReply: ControlReply {
    let rows = updates.map { update -> [String: Any] in
      let row: [String: Any] = [
        "name": update.kind.id, "line": update.kind.line(ofVersion: update.installed),
        "installed": update.installed,
        "offered": update.version
          + (update.version == update.installed ? ", a newer build of it" : ""),
      ]
      return update.adds.isEmpty ? row : row.merging(["adds": update.adds]) { $1 }
    }
    let lines = rows.map { row in
      (["name", "line", "installed", "offered"].map { row[$0] as? String ?? "" }
        + ((row["adds"] as? [String]).map { ["adds \($0.joined(separator: ", "))"] } ?? []))
        .joined(separator: "\t")
    }
    let next =
      Caller.isAgent
      ? "The person updates them, in the window of \(appName) or with "
        + "\(appName.lowercased()) update."
      : "Next: \(appName.lowercased()) update [name] [line]"
    return ControlReply(
      text: rows.isEmpty
        ? listed.isEmpty ? "There is no list of programs yet." : "Nothing to update."
        : (lines + [next]).joined(separator: "\n"),
      json: Self.json(["updates": rows]))
  }

  func mailPage(of service: ServiceModel) -> String {
    "http://127.0.0.1:\(ServiceKind.mailPagePort(forSMTP: service.port))"
  }

  private struct Mail: Decodable {
    struct Person: Decodable {
      let name, address: String
      enum CodingKeys: String, CodingKey {
        case name = "Name"
        case address = "Address"
      }
      var text: String { name.isEmpty ? address : "\(name) <\(address)>" }
    }
    struct File: Decodable {
      let name: String
      enum CodingKeys: String, CodingKey { case name = "FileName" }
    }
    struct Row: Decodable {
      let id: String
      let from: Person?
      let to: [Person]?
      let subject, created, snippet: String
      let attachments: Int
      enum CodingKeys: String, CodingKey {
        case id = "ID"
        case from = "From"
        case to = "To"
        case subject = "Subject"
        case created = "Created"
        case snippet = "Snippet"
        case attachments = "Attachments"
      }
    }
    struct Rows: Decodable {
      let messages: [Row]
      let count: Int
      enum CodingKeys: String, CodingKey {
        case messages
        case count = "messages_count"
      }
    }
    let id: String
    let from: Person?
    let to: [Person]?
    let subject, date, text: String
    let attachments: [File]?
    enum CodingKeys: String, CodingKey {
      case id = "ID"
      case from = "From"
      case to = "To"
      case subject = "Subject"
      case date = "Date"
      case text = "Text"
      case attachments = "Attachments"
    }
  }

  // note: Mailpit marks a mail it gives in full as read; an answer holds at most 60,000
  // characters of its text.
  func caughtMail(_ verb: String, _ rest: [String]) async -> ControlReply {
    guard let service = services.first(where: { $0.kind == .mailpit }) else {
      return ControlReply(
        status: 1,
        text: "Mailpit is not installed. First: \(way("install", ["name": "mailpit"]))")
    }
    guard service.isRunning else {
      return ControlReply(
        status: 1, text: "Mailpit is stopped. First: \(way("start", ["name": service.id]))")
    }
    let parts = Self.parts(of: ["mail", verb] + rest)
    let recipient = parts.values["--to"]
    let page = mailPage(of: service)
    let ask = { (path: String) async -> (data: Data, status: Int)? in
      guard let url = URL(string: "\(page)/api/v1/\(path)"),
        let (data, answer) = try? await URLSession.shared.data(from: url)
      else { return nil }
      return (data, (answer as? HTTPURLResponse)?.statusCode ?? 0)
    }
    let search = recipient.flatMap {
      "to:\"\($0.replacing("\"", with: ""))\"".addingPercentEncoding(
        withAllowedCharacters: .alphanumerics)
    }
    let rows = { (limit: Int) async -> Mail.Rows? in
      let path = search.map { "search?query=\($0)&limit=\(limit)" } ?? "messages?limit=\(limit)"
      return await ask(path).flatMap { try? JSONDecoder().decode(Mail.Rows.self, from: $0.data) }
    }
    let silent = ControlReply(status: 1, text: "Mailpit did not answer at \(page).")
    let none = recipient.map { "No mail to \($0) was caught." } ?? "No mail was caught yet."
    if verb == "list" {
      guard let found = await rows(50) else { return silent }
      let lines = found.messages.map { row in
        Self.row([
          row.id, row.created, row.to?.map(\.address).joined(separator: ", ") ?? "",
          row.subject,
        ])
      }
      let more =
        found.count > lines.count
        ? ["The newest \(lines.count) of \(found.count)."] : []
      return ControlReply(
        text: lines.isEmpty ? none : (lines + more).joined(separator: "\n"),
        json: Self.json([
          "page": page, "total": found.count,
          "messages": found.messages.map { row in
            [
              "id": row.id, "from": row.from?.text ?? "", "to": row.to?.map(\.text) ?? [],
              "subject": row.subject, "date": row.created, "snippet": row.snippet,
              "attachments": row.attachments,
            ] as [String: Any]
          },
        ]))
    }
    guard var id = parts.words.dropFirst(2).first, id.wholeMatch(of: /[A-Za-z0-9_-]+/) != nil else {
      return ControlReply(status: 64, text: Self.form("mail show"))
    }
    if id == "latest" {
      guard let found = await rows(1) else { return silent }
      guard let newest = found.messages.first else { return ControlReply(status: 1, text: none) }
      id = newest.id
    }
    guard let answer = await ask("message/\(id)") else { return silent }
    guard let mail = try? JSONDecoder().decode(Mail.self, from: answer.data), answer.status == 200
    else {
      return ControlReply(
        status: 1, text: "There is no caught mail \(id). Those there are: \(way("mail", [:]))")
    }
    let (text, isCut) = (String(mail.text.prefix(60_000)), mail.text.count > 60_000)
    let files = mail.attachments?.map(\.name) ?? []
    let shown = "\(page)/view/\(id).html"
    let to = mail.to?.map(\.text) ?? []
    let head = [
      ["id", id], ["from", mail.from?.text ?? ""], ["to", to.joined(separator: ", ")],
      ["subject", mail.subject], ["date", mail.date], ["attachments", Self.list(files)],
      ["page", shown],
    ].map(Self.row)
    return ControlReply(
      text: (head + ["", text] + (isCut ? ["Cut at 60,000 characters."] : []))
        .joined(separator: "\n"),
      json: Self.json([
        "message": [
          "id": id, "from": mail.from?.text ?? "", "to": to, "subject": mail.subject,
          "date": mail.date, "text": text, "attachments": files, "page": shown, "cut": isCut,
        ] as [String: Any]
      ]))
  }
}
