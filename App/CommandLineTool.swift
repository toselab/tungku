import Core
import Foundation

enum CommandLineTool {
  static func list(in locations: Locations, defaults: UserDefaults) -> [String] {
    let https = ServiceKind.port(named: "httpsPort", in: defaults, default: 443)
    let sites = SiteStore(folder: locations.root.appending(path: "sites")).all().map { site in
      let address = "https://\(site.address)\(https == 443 ? "" : ":\(https)")"
      return "site\t\(address)\t\(site.folder.path)\t\(site.php.map { "PHP \($0)" } ?? "-")"
    }
    let kinds = [ServiceKind.apache, .nginx] + ServiceKind.all + ServiceKind.tools
    let services = kinds.flatMap { kind in
      kind.installed(in: locations).map { program in
        let address = "127.0.0.1:\(kind.port(of: program, in: defaults))"
        let isUp = Setup.isAlive(pidIn: kind.pidFile(of: program, in: locations))
        let state = isUp ? "running" : "stopped"
        return "service\t\(kind.title(program))\t\(address)\t\(state)\t\(program.version)"
      }
    }
    let php = PHP.lines(in: locations).sorted { $0.key < $1.key }.map { line, program in
      let command = Launchers.folder(in: locations).appending(path: "php\(line)").path
      return "php\t\(line)\t\(command)\t\(program.version)"
    }
    let languages = ([ServiceKind.node] + ServiceKind.runtimes.map(\.kind)).flatMap { kind in
      kind.installed(in: locations).map { "language\t\(kind.name)\t\($0.version)" }
    }
    return sites + services + php + languages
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
      for line in list(in: locations, defaults: defaults) { print(line) }
      return 0
    case "mcp":
      let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString")
      while let line = readLine() {
        let answer = MCP.answer(
          to: Data(line.utf8), name: appName.lowercased(), version: version as? String ?? "0",
          instructions: AgentSkill.instructions(
            app: appName, skills: locations.root.appending(path: "skill").path)
        ) { Control.ask($0, folder: folder, socket: socket, appName: appName) }
        if let answer { FileHandle.standardOutput.write(answer + Data([10])) }
      }
      return 0
    case "help", "--help", "-h":
      for (words, meaning) in AppModel.usage {
        print(AgentSkill.line(appName.lowercased(), words, meaning))
      }
      return 0
    default:
      let request = ControlRequest(arguments: arguments, folder: folder)
      guard let reply = Control.send(request, to: socket) else {
        print("\(appName) is not running. Open it, then try again.")
        return 69
      }
      if !reply.text.isEmpty { print(reply.text) }
      if let run = reply.run, let program = run.first {
        fflush(stdout)
        let words = run.map { strdup($0) } + [nil]
        execv(program, words)
      }
      return reply.status
    }
  }
}
