import Core
import Foundation

enum CommandLineTool {
  @MainActor static func list(
    in locations: Locations, defaults: UserDefaults
  ) -> [(part: String, line: String, row: [String: Any])] {
    let https = ServiceKind.port(named: "httpsPort", in: defaults, default: 443)
    let sites = SiteStore(folder: locations.root.appending(path: "sites")).all().map { site in
      let address = "https://\(site.address)\(https == 443 ? "" : ":\(https)")"
      let row = [
        "name": site.name, "address": address, "folder": site.folder.path, "php": site.php ?? "",
      ]
      return (
        "sites",
        "site\t\(address)\t\(site.folder.path)\t\(site.php.map { "PHP \($0)" } ?? "-")",
        row as [String: Any]
      )
    }
    let kinds = [ServiceKind.apache, .nginx] + ServiceKind.all + ServiceKind.tools
    let services = kinds.flatMap { kind in
      kind.installed(in: locations).map { program in
        let port = kind.port(of: program, in: defaults)
        let isUp = Setup.isAlive(pidIn: kind.pidFile(of: program, in: locations))
        let title = kind.title(program)
        let row: [String: Any] = [
          "id": kind.instance(program), "title": title, "host": "127.0.0.1", "port": port,
          "running": isUp, "version": program.version,
        ]
        return (
          "services",
          "service\t\(title)\t127.0.0.1:\(port)\t\(isUp ? "running" : "stopped")\t"
            + program.version, row
        )
      }
    }
    let php = PHP.lines(in: locations).sorted { $0.key < $1.key }.map { line, program in
      let command = Launchers.folder(in: locations).appending(path: "php\(line)").path
      let row = ["line": line, "command": command, "version": program.version]
      return ("php", "php\t\(line)\t\(command)\t\(program.version)", row as [String: Any])
    }
    let languages = ([ServiceKind.node] + ServiceKind.runtimes.map(\.kind)).flatMap { kind in
      kind.installed(in: locations).map {
        (
          "languages", "language\t\(kind.name)\t\($0.version)",
          ["name": kind.id, "version": $0.version] as [String: Any]
        )
      }
    }
    let catalog = Catalog(folder: AppModel.catalogFolder(in: defaults, locations))
    let offered = AppModel.listed(in: catalog).compactMap { offer in
      let (kind, version) = (offer.kind, offer.entry.version)
      let isInstalled = locations.allInstalled(kind.id).contains {
        kind.isSameLine($0.version, version)
      }
      let line = kind.line(ofVersion: version)
      return isInstalled
        ? nil
        : (
          "offered", "offered\t\(kind.id) \(line)\t\(version)",
          ["name": kind.id, "line": line, "version": version] as [String: Any]
        )
    }
    return sites + services + php + languages + offered
  }

  nonisolated static func work(in status: String) -> String? {
    struct Status: Decodable {
      struct Work: Decodable {
        let what: String
        let receivedBytes, totalBytes: Int64?
      }
      let work: [Work]
    }
    let rows = (try? JSONDecoder().decode(Status.self, from: Data(status.utf8)))?.work ?? []
    let lines = rows.map { row in
      guard let received = row.receivedBytes, let total = row.totalBytes, total > 0 else {
        return row.what
      }
      return "\(row.what), \(received / 1_000_000) of \(total / 1_000_000) MB"
    }
    return lines.isEmpty ? nil : lines.joined(separator: "; ")
  }

  private static func tell(_ reply: ControlReply) -> Int32 {
    let stream = reply.status == 0 ? FileHandle.standardOutput : .standardError
    if !reply.text.isEmpty { stream.write(Data("\(reply.text)\n".utf8)) }
    if let note = reply.note { FileHandle.standardError.write(Data("\(note)\n".utf8)) }
    return reply.status
  }

  @MainActor static func run(
    _ arguments: [String], defaults: UserDefaults = AppModel.settings
  ) -> Int32 {
    let command = arguments.first ?? "help"
    let locations = AppModel.locations(in: defaults)
    let folder = FileManager.default.currentDirectoryPath
    let socket = Control.socket(in: locations)
    let apache = ServiceKind.apache
    let https = ServiceKind.port(named: "httpsPort", in: defaults, default: 443)
    if !["help", "--help", "-h", "--version"].contains(command),
      let reply = AppModel.reply(toHelpOrUnknown: arguments)
    {
      return tell(reply)
    }
    switch command {
    case "check":
      let checks =
        Setup.checks(
          locations: locations,
          httpPort: apache.installed(in: locations).first.map {
            apache.port(of: $0, in: defaults)
          } ?? apache.port(in: defaults),
          httpsPort: https, appName: appName,
          path: ProcessInfo.processInfo.environment["PATH"] ?? "")
        + [Notices.permissionNow().map(Notices.check)].compactMap(\.self)
      for check in checks {
        let mark = check.passed ? "ok  " : check.isOptional ? "off " : "FAIL"
        print("\(mark) \(check.title): \(check.state)")
        print("     \(check.detail)")
      }
      return checks.contains(where: \.needsAttention) ? 1 : 0
    case "list":
      let found = list(in: locations, defaults: defaults)
      guard arguments.contains("--json") else {
        for one in found { print(one.line.harmless) }
        return 0
      }
      let parts = ["sites", "services", "php", "languages", "offered"].map { part in
        (part, found.filter { $0.part == part }.map(\.row))
      }
      print(AppModel.json(Dictionary(uniqueKeysWithValues: parts)))
      return 0
    case "mcp":
      let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString")
      let ask = { @Sendable (words: [String], call: String?) in
        Control.ask(words, folder: folder, socket: socket, appName: appName, call: call)
      }
      MCP.serve(
        name: appName.lowercased(), version: version as? String ?? "0",
        instructions: AgentSkill.instructions(
          app: appName, skills: locations.root.appending(path: "skill").path),
        read: { readLine() },
        write: { FileHandle.standardOutput.write($0 + Data([10])) },
        doing: { ask(["status"], nil).json.flatMap(work) },
        cancel: { Control.cancel($0, socket: socket) }, call: { ask($0, $1) })
      return 0
    case "help", "--help", "-h":
      let words = arguments.dropFirst().filter { !["--help", "-h"].contains($0) }
      let lines = AppModel.lines(of: words)
      return tell(
        words.isEmpty
          ? ControlReply(text: AppModel.help)
          : lines.isEmpty ? AppModel.unknown(words) : ControlReply(text: lines))
    case "version", "--version":
      let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString")
      print("\(appName) \(version as? String ?? "")")
      return 0
    default:
      let request = ControlRequest(arguments: arguments, folder: folder)
      guard let reply = Control.send(request, to: socket) else {
        return tell(
          ControlReply(status: 69, text: "\(appName) is not running. Open it, then try again."))
      }
      let status = tell(reply)
      if let run = reply.run, let program = run.first {
        let words = run.map { strdup($0) } + [nil]
        execv(program, words)
      }
      return status
    }
  }
}
