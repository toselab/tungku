import Foundation

public enum Connections {
  public static func database(_ kind: ServiceKind, port: Int, name: String) -> [String] {
    let driver = kind == .postgresql ? "pgsql" : kind.id
    let scheme = kind == .postgresql ? "postgresql" : "mysql"
    let user = kind.user ?? ""
    return [
      "DB_CONNECTION=\(driver)", "DB_HOST=127.0.0.1", "DB_PORT=\(port)", "DB_DATABASE=\(name)",
      "DB_USERNAME=\(user)", "DB_PASSWORD=",
      "DATABASE_URL=\(scheme)://\(user)@127.0.0.1:\(port)/\(name)",
    ]
  }

  public static func mail(port: Int) -> [String] {
    [
      "MAIL_MAILER=smtp", "MAIL_HOST=127.0.0.1", "MAIL_PORT=\(port)", "MAIL_USERNAME=",
      "MAIL_PASSWORD=", "MAILER_DSN=smtp://127.0.0.1:\(port)",
    ]
  }

  // note: Laravel reads REDIS_URL for its cache and for its queue alike, and clearing the
  // cache empties the whole database: a Laravel site gets a second database for its cache,
  // sixteen above its own, and no REDIS_URL. The servers start with 32 databases for that.
  public static func cache(
    _ kind: ServiceKind, port: Int, number: Int? = nil, ownCacheDatabase: Bool = false
  ) -> [String] {
    if kind == .memcached { return ["MEMCACHED_HOST=127.0.0.1", "MEMCACHED_PORT=\(port)"] }
    let server = ["REDIS_HOST=127.0.0.1", "REDIS_PORT=\(port)"]
    guard let number else { return server + ["REDIS_URL=redis://127.0.0.1:\(port)"] }
    return server + ["REDIS_DB=\(number)"]
      + (ownCacheDatabase
        ? ["REDIS_CACHE_DB=\(number + 16)"] : ["REDIS_URL=redis://127.0.0.1:\(port)/\(number)"])
  }

  // note: the key names of Laravel's own files and guides. Left out on purpose: the lines that
  // choose behaviour (SCOUT_DRIVER, FILESYSTEM_DISK), a bucket the person has to make
  // (AWS_BUCKET) and Meilisearch's key, which the server here does not ask for.
  public static func store(_ kind: ServiceKind, port: Int, database: String) -> [String] {
    let key = { (id: String) in kind.keys.first { $0.id == id }?.value ?? "" }
    return switch kind {
    case .meilisearch: ["MEILISEARCH_HOST=http://127.0.0.1:\(port)"]
    case .typesense:
      [
        "TYPESENSE_HOST=127.0.0.1", "TYPESENSE_PORT=\(port)", "TYPESENSE_PROTOCOL=http",
        "TYPESENSE_API_KEY=\(key("API key"))",
      ]
    case .mongodb: ["MONGODB_URI=mongodb://127.0.0.1:\(port)", "MONGODB_DATABASE=\(database)"]
    case .rustfs:
      [
        "AWS_ACCESS_KEY_ID=\(key("Access key"))", "AWS_SECRET_ACCESS_KEY=\(key("Secret key"))",
        "AWS_DEFAULT_REGION=\(key("Region"))", "AWS_ENDPOINT=http://127.0.0.1:\(port)",
        "AWS_USE_PATH_STYLE_ENDPOINT=true",
      ]
    default: []
    }
  }

  public static func freeCacheNumber(among sites: [Site]) -> Int? {
    let taken = Set(sites.compactMap(\.cacheNumber))
    return (1...15).first { !taken.contains($0) }
  }

  static func values(inEnvOf folder: URL) -> [String: String] {
    guard let text = try? String(contentsOf: folder.appending(path: ".env"), encoding: .utf8)
    else { return [:] }
    var values: [String: String] = [:]
    for line in text.split(whereSeparator: \.isNewline) {
      let parts = line.split(separator: "=", maxSplits: 1)
      guard parts.count == 2 else { continue }
      values[parts[0].trimmingCharacters(in: .whitespaces)] =
        parts[1].trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
    }
    return values
  }

  // note: reads DB_DATABASE and DB_PORT of the site's .env file only; a site that names its
  // database another way (DATABASE_URL, a settings file) gives nothing.
  public static func databaseNamed(inEnvOf folder: URL) -> (name: String, port: Int?)? {
    let values = values(inEnvOf: folder)
    guard let name = values["DB_DATABASE"], !name.isEmpty, values["DB_CONNECTION"] != "sqlite"
    else { return nil }
    return (name, values["DB_PORT"].flatMap { Int($0) })
  }

  static let drivers = [
    "CACHE_STORE", "CACHE_DRIVER", "SESSION_DRIVER", "QUEUE_CONNECTION", "BROADCAST_CONNECTION",
    "BROADCAST_DRIVER",
  ]

  // note: a port counts when the site's .env file or one of the site's own values names it
  // under a key ending in _PORT, after 127.0.0.1, localhost or [::1], or in the name of one of
  // our MySQL or MariaDB sockets. Left out: the DB_ lines of a site on SQLite, and the REDIS_
  // lines of a site that names its cache, session, queue or broadcast driver and has none on
  // redis (Laravel's defaults). A site that uses Redis in its own code adds it under "Uses".
  public static func ports(namedBy site: Site) -> Set<Int> {
    let values = values(inEnvOf: site.folder).merging(site.environment ?? [:]) { $1 }
    let isOnSQLite = values["DB_CONNECTION"] == "sqlite"
    let named = drivers.compactMap { values[$0] }
    let leavesOutRedis = !named.isEmpty && !named.contains("redis")
    var ports: Set<Int> = []
    for (key, value) in values
    where !key.hasPrefix("#") && !(isOnSQLite && key.hasPrefix("DB_"))
      && !(leavesOutRedis && key.hasPrefix("REDIS_"))
    {
      if key.hasSuffix("_PORT"), let port = value.prefixMatch(of: /\d+/) {
        ports.insert(Int(port.output) ?? 0)
      }
      for found in value.matches(of: /(?:127\.0\.0\.1|localhost|\[::1\]):(\d+)/) {
        ports.insert(Int(found.1) ?? 0)
      }
      if let socket = value.firstMatch(of: /(?:mysql|mariadb)-(\d+)\.sock$/) {
        ports.insert(Int(socket.1) ?? 0)
      }
    }
    return ports
  }

  // note: a key the text names, also as a comment, gets its line replaced; with `adding` the
  // other lines go to the end. Every other line stays as it is. `changed` and `added` hold key
  // names only: a value may be a secret.
  public static func merge(
    _ lines: [String], into text: String, adding: Bool = true
  ) -> (text: String, changed: [String], added: [String]) {
    var text = text
    var changed: [String] = []
    var added: [String] = []
    for line in lines {
      let key = String(line.prefix { $0 != "=" })
      let own = try? Regex("(?m)^[ \\t]*\(key)[ \\t]*=.*$")
      let commented = try? Regex("(?m)^[ \\t]*#[ \\t]*\(key)[ \\t]*=.*$")
      if let match = own.flatMap({ text.firstMatch(of: $0) })
        ?? commented.flatMap({ text.firstMatch(of: $0) })
      {
        let now = String(text[match.range])
        let value = { (line: String) in
          line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).last?
            .trimmingCharacters(in: CharacterSet(charactersIn: " \"'\r"))
        }
        if now.contains("#") || value(now) != value(line) {
          text.replaceSubrange(match.range, with: line)
          changed.append(key)
        }
      } else if adding {
        added.append(key)
        text += (text.isEmpty || text.hasSuffix("\n") ? "" : "\n") + line + "\n"
      }
    }
    return (text, changed, added)
  }

  // note: the file is written in place, so its permissions stay; the copy made first is the
  // way back.
  public static func write(_ lines: [String], toEnvOf folder: URL, copyNamed copy: String) throws {
    let file = folder.appending(path: ".env")
    let merged = merge(lines, into: try String(contentsOf: file, encoding: .utf8))
    guard !(merged.changed + merged.added).isEmpty else { return }
    let kept = folder.appending(path: copy)
    try? FileManager.default.removeItem(at: kept)
    try FileManager.default.copyItem(at: file, to: kept)
    try Data(merged.text.utf8).write(to: file)
  }

  public static func databaseName(for site: String) -> String {
    let name = site.replacing("-", with: "_")
    return name.first?.isLetter == true ? name : "db_\(name)"
  }
}
