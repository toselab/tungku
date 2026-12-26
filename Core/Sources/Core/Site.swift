import Foundation

public struct SiteCommand: Codable, Equatable, Identifiable, Sendable {
  public var name: String
  public var command: String
  public var runs: Bool?

  public init(name: String, command: String, runs: Bool? = nil) {
    self.name = name
    self.command = command
    self.runs = runs
  }

  public var id: String { slug }
  public var isOn: Bool { runs == true }
  public var slug: String {
    name.lowercased().replacing(/[^a-z0-9]+/, with: "-").trimmingCharacters(
      in: CharacterSet(charactersIn: "-"))
  }

  var problem: String? {
    if slug.isEmpty || name.count > 40 || name.contains(where: \.isNewline) {
      return localized("A command's name has a letter or digit and at most 40 characters.")
    }
    if command.trimmingCharacters(in: .whitespaces).isEmpty
      || command.contains(/[;&|<>`\n\r]|\$\(/)
    {
      return localized("\(name): a command is one program with its arguments, on one line.")
    }
    return nil
  }
}

public struct SiteDatabase: Codable, Hashable, Sendable {
  public var server: String
  public var name: String

  public init(server: String, name: String) {
    self.server = server
    self.name = name
  }
}

public struct Site: Codable, Equatable, Identifiable, Sendable {
  public var name: String
  public var folder: URL
  public var extraNames: [String]
  public var webRoot: String?
  public var php: String?

  public var proxy: Int?
  public var shared: Bool?
  public var server: String?
  public var rules: String?
  public var environment: [String: String]?
  public var commands: [SiteCommand]?
  public var database: SiteDatabase?
  public var cacheNumber: Int?
  public var title: String?
  public var uses: [String]?
  public var usesNot: [String]?
  public var startsAtOpen: Bool?
  public var sleeps: Bool?
  public var setAside: [String]?

  public init(
    name: String, folder: URL, extraNames: [String] = [], webRoot: String? = nil,
    php: String? = nil, proxy: Int? = nil
  ) {
    self.proxy = proxy
    self.name = name
    self.folder = folder
    self.extraNames = extraNames
    self.webRoot = webRoot?.isEmpty == true ? nil : webRoot
    self.php = php
  }

  public var documentRoot: URL {
    proxy == nil ? webRoot.map { folder.appending(path: $0) } ?? folder : folder
  }

  public var id: String { name }
  public var address: String { "\(name).local" }
  public var label: String { title ?? name }
  public mutating func setServerPort(_ port: Int?) {
    if let proxy, environment?["PORT"] == "\(proxy)" {
      environment?["PORT"] = port.map(String.init)
      if environment?.isEmpty == true { environment = nil }
    }
    proxy = port
  }

  public var names: [String] { [address] + extraNames }
  public var isShared: Bool { shared == true }
  public var usesNginx: Bool { server == "nginx" && proxy == nil }

  public static let defaultRules = """
    location / {
      try_files $uri $uri/ /index.php?$query_string;
    }
    """

  public static let keptNames = ["adminer", "mailpit", "pgweb", "phpcacheadmin", "phpmyadmin"]

  public static func isValidName(_ name: String) -> Bool {
    name.wholeMatch(of: /[a-z0-9]([a-z0-9-]{0,56}[a-z0-9])?/) != nil
  }

  public var problem: String? {
    if !Site.isValidName(name) {
      return localized(
        """
        A site name has at most 58 small letters, digits and hyphens, \
        and starts and ends with a letter or digit.
        """)
    }
    let labels = extraNames.map { $0.split(separator: ".", omittingEmptySubsequences: false) }
    if !labels.allSatisfy({
      $0.last == "local" && $0.dropLast().allSatisfy { Site.isValidName(String($0)) }
        && $0.count > 1
    }) {
      return localized(
        "More addresses end in .local and have only small letters, digits and hyphens.")
    }
    if let webRoot, webRoot.hasPrefix("/") || webRoot.split(separator: "/").contains("..") {
      return localized("The public folder is a folder inside the site's folder.")
    }
    if let php, php.wholeMatch(of: /[0-9]+\.[0-9]+/) == nil {
      return localized("The PHP version is written like 8.5.")
    }
    if let server, server != "nginx" { return localized("The web server is Apache or nginx.") }
    if let proxy, !(1...65535).contains(proxy) {
      return localized("The port is a number from 1 to 65535.")
    }
    if let cacheNumber, !(0...15).contains(cacheNumber) {
      return localized("The cache database is a number from 0 to 15.")
    }
    if let database, !Database.isValidName(database.name) {
      return localized("\(database.name) is not a usable database name.")
    }
    var depth = 0
    for character in rules ?? "" where depth >= 0 {
      depth += character == "{" ? 1 : character == "}" ? -1 : 0
    }
    if depth != 0 {
      return localized("The rewrite rules open and close a different number of brackets.")
    }
    for (key, value) in (environment ?? [:]).sorted(by: { $0.key < $1.key })
    where key.wholeMatch(of: /[A-Za-z_][A-Za-z0-9_]*/) == nil || value.contains(where: \.isNewline)
    {
      return localized(
        """
        \(key) is not a usable environment value: its name has letters, digits and \
        underscores, and its value is one line.
        """)
    }
    if let problem = (commands ?? []).lazy.compactMap(\.problem).first { return problem }
    if Set((commands ?? []).map(\.slug)).count != (commands ?? []).count {
      return localized("Two commands have the same name.")
    }
    var isFolder: ObjCBool = false
    if !FileManager.default.fileExists(atPath: documentRoot.path, isDirectory: &isFolder)
      || !isFolder.boolValue
    {
      return webRoot == nil
        ? localized("The site's folder does not exist.")
        : localized("The public folder does not exist in the site's folder.")
    }
    if let webRoot {
      let root = folder.appending(path: webRoot)
      let parts = { (place: URL) in URL(filePath: Launchers.physical(place)).pathComponents }
      if FileManager.default.fileExists(atPath: root.path),
        !parts(root).starts(with: parts(folder))
      {
        return localized("The public folder is a folder inside the site's folder.")
      }
    }
    if documentRoot.path.contains(where: \.isNewline) {
      return localized("The folder's name has a line break in it.")
    }
    if documentRoot.path.contains("?") {
      return localized(
        "The folder's path has a question mark in it, which breaks rewrite rules; rename it.")
    }
    return nil
  }
}

// note: what a site needs besides its folder, to hand on with the project; the values of the
// environment are left out because they can be secrets.
public struct SiteSetup: Codable, Equatable, Sendable {
  public var name: String
  public var webRoot: String?
  public var php: String?
  public var server: String?
  public var rules: String?
  public var environment: [String]?
  public var commands: [SiteCommand]?
  public var ownServer: Bool?
  public var uses: [String]?
  public var usesNot: [String]?

  public init(of site: Site) {
    (name, webRoot, php) = (site.name, site.webRoot, site.php)
    (server, rules) = (site.server, site.rules)
    environment = site.environment?.keys.sorted()
    commands = site.commands
    ownServer = site.proxy == nil ? nil : true
    (uses, usesNot) = (site.uses, site.usesNot)
  }

  public func site(in folder: URL, port: Int) -> Site {
    var site = Site(name: name, folder: folder, webRoot: webRoot, php: php)
    (site.server, site.rules, site.commands) = (server, rules, commands)
    (site.uses, site.usesNot) = (uses, usesNot)
    site.environment = environment.map { names in
      Dictionary(uniqueKeysWithValues: names.map { ($0, $0 == "PORT" ? "\(port)" : "") })
    }
    if ownServer == true { site.proxy = port }
    return site
  }
}

public struct SiteProblem: LocalizedError, Equatable {
  public let message: String
  public var errorDescription: String? { message }
}

public struct SiteStore: Sendable {
  public let folder: URL

  public init(folder: URL) {
    self.folder = folder
  }

  public func all() -> [Site] {
    let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
    return
      files
      .filter { $0.hasSuffix(".json") }
      .compactMap { try? Data(contentsOf: folder.appending(path: $0)) }
      .compactMap { try? JSONDecoder().decode(Site.self, from: $0) }
      .sorted { $0.name < $1.name }
  }

  public func save(_ site: Site) throws {
    if let problem = site.problem { throw SiteProblem(message: problem) }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(site).write(to: file(site.name), options: .atomic)
  }

  public func remove(_ name: String) throws {
    guard Site.isValidName(name) else { return }
    try FileManager.default.removeItem(at: file(name))
  }

  private func file(_ name: String) -> URL { folder.appending(path: "\(name).json") }
}
