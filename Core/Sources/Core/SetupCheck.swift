import Foundation

public struct SetupCheck: Sendable, Identifiable, Equatable {
  public let title: String
  public let state: String
  public let detail: String
  public let passed: Bool
  public var isOptional = false
  public var isAdvice = false

  public init(
    title: String, state: String, detail: String, passed: Bool, isOptional: Bool = false,
    isAdvice: Bool = false
  ) {
    (self.title, self.state, self.detail) = (title, state, detail)
    (self.passed, self.isOptional, self.isAdvice) = (passed, isOptional, isAdvice)
  }

  public var id: String { title }
  public var needsAttention: Bool { !passed && !isOptional }
}

public enum Setup {
  public static var certificateTitle: String { localized("HTTPS certificate") }

  public static func checks(
    locations: Locations, httpPort: Int, httpsPort: Int, appName: String, path: String,
    answers: (String) -> Bool = answersOnThisMac, developerTools: Bool? = nil,
    place: String? = nil
  ) -> [SetupCheck] {
    let unmoved =
      place.map(runsUnmoved) == true
      ? [
        SetupCheck(
          title: localized("Applications folder"), state: localized("Not moved yet"),
          detail: localized(
            """
            \(appName) runs from its disk image or from Downloads, where it cannot update \
            itself. Quit it, drag it to the Applications folder and open it there.
            """), passed: false, isAdvice: true)
      ] : []
    let ownsPorts = isAlive(pidIn: WebServer.pidFile(in: locations))
    let taken = [httpPort, httpsPort].filter { !ownsPorts && somethingListens(on: $0) }
    let ports = SetupCheck(
      title: localized("Ports \(String(httpPort)) and \(String(httpsPort))"),
      state: ownsPorts
        ? localized("Used by \(appName)")
        : taken.isEmpty ? localized("Free") : localized("Used by another app"),
      detail: ownsPorts
        ? localized("\(appName)'s web server is running on them.")
        : taken.isEmpty
          ? localized("No other app on this Mac is using them. They need no password.")
          : taken.count == 1
            ? localized(
              """
              Port \(String(taken[0])) is taken. \
              Quit the other app, or change the ports on Apache's page.
              """)
            : localized(
              """
              Port \(String(taken[0])) and \(String(taken[1])) is taken. \
              Quit the other app, or change the ports on Apache's page.
              """),
      passed: taken.isEmpty)

    let isTrusted = CertificateAuthority(folder: locations.root.appending(path: "certs")).isTrusted
    let certificate = SetupCheck(
      title: certificateTitle,
      state: isTrusted ? localized("Trusted") : localized("Not trusted yet"),
      detail: isTrusted
        ? localized("Made on this Mac and kept in your login keychain.")
        : localized(
          """
          Press Trust on \(appName)'s Home or in its Settings, Network. \
          It takes one Touch ID or password prompt.
          """),
      passed: isTrusted)

    let sites = SiteStore(folder: locations.root.appending(path: "sites")).all()
    let silent = sites.flatMap(\.names).first { !answers($0) }
    let names = SetupCheck(
      title: localized("Site names"),
      state: sites.isEmpty
        ? localized("No sites yet")
        : silent == nil ? localized("Announced") : localized("Not answering"),
      detail: silent.map {
        localized(
          """
          \($0) does not answer. Open \(appName), and allow it under System Settings, \
          Privacy & Security, Local Network.
          """)
      } ?? localized("Every site name answers on this Mac."),
      passed: silent == nil)

    let folder = Launchers.folder(in: locations).path
    let isOnPath = path.split(separator: ":").contains { $0 == folder }
    let terminal = SetupCheck(
      title: localized("Commands in Terminal"),
      state: isOnPath ? localized("Ready") : localized("Not set up"),
      detail: isOnPath
        ? localized("php and the database commands in Terminal are the ones \(appName) installed.")
        : localized(
          """
          Switch on "Use \(appName)'s tools in Terminal" in Settings, then open a new Terminal \
          window. By hand: add this line to ~/.zshrc: export PATH="\(folder):$PATH"
          """),
      passed: isOnPath, isOptional: true)
    let compiling = [ServiceKind.rust, .ruby, .python].filter {
      !$0.installed(in: locations).isEmpty
    }
    guard !compiling.isEmpty else { return [ports, certificate, names, terminal] + unmoved }
    let hasTools = developerTools ?? hasDeveloperTools
    let tools = SetupCheck(
      title: localized("Developer tools"),
      state: hasTools ? localized("Installed") : localized("Not installed"),
      detail: hasTools
        ? localized(
          "Apple's Command Line Tools compile Rust programs and packages with native code.")
        : localized(
          """
          \(compiling.map(\.name).formatted()) compile native code with Apple's Command Line \
          Tools. In Terminal: xcode-select --install
          """),
      passed: hasTools, isOptional: true)
    return [ports, certificate, names, terminal, tools] + unmoved
  }

  // note: a downloaded app that was opened without being moved runs from its disk image, from
  // Downloads or from a place of macOS's own, read-only: there an update cannot replace it,
  // and the command in Terminal is gone when the image is ejected.
  public static func runsUnmoved(_ place: String) -> Bool {
    place.hasPrefix("/Volumes/") || place.contains("/AppTranslocation/")
      || place.hasPrefix(NSHomeDirectory() + "/Downloads/")
  }

  public static var hasDeveloperTools: Bool {
    ((try? Tool.run("/usr/bin/xcode-select", ["-p"])) ?? "")
      .split(separator: "\n").first.map { path in
        FileManager.default.fileExists(atPath: "\(path)/usr/bin/cc")
          || FileManager.default.fileExists(
            atPath: "\(path)/Toolchains/XcodeDefault.xctoolchain/usr/bin/cc")
      } ?? false
  }

  // note: a shared site's name is announced with this Mac's network address, not 127.0.0.1.
  public static func answersOnThisMac(_ name: String) -> Bool {
    let found = (try? Tool.run("/usr/bin/dscacheutil", ["-q", "host", "-a", "name", name])) ?? ""
    let own = LocalNetwork.addresses().map { $0.address.map(String.init).joined(separator: ".") }
    let wanted = Set((["127.0.0.1"] + own).map { "ip_address: \($0)" })
    return found.split(separator: "\n").contains {
      wanted.contains($0.trimmingCharacters(in: .whitespaces))
    }
  }

  public static func shellPath() -> String {
    (try? Tool.run("/bin/zsh", ["-ic", "print -r -- $PATH"]))?
      .split(separator: "\n").last.map(String.init) ?? ""
  }

  public static func isAlive(pidIn file: URL) -> Bool {
    guard let text = try? String(contentsOf: file, encoding: .utf8),
      let pid = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines))
    else { return false }
    return kill(pid, 0) == 0
  }
}
