import Foundation

public struct ServiceOption: Identifiable, Sendable {
  public let id: String
  public let title: String
  public let detail: String
  public let choices: [(title: String, arguments: [String])]
}

public struct ServiceKey: Identifiable, Sendable {
  public let id: String
  public let value: String

  public var title: String {
    switch id {
    case "API key": localized("API key")
    case "Access key": localized("Access key")
    case "Secret key": localized("Secret key")
    case "Region": localized("Region")
    default: id
    }
  }
}

public struct ServiceKind: Identifiable, Equatable, Sendable {
  public enum Category: Sendable { case cache, database, store, webServer, language, tool }

  struct Paths {
    let program: URL
    let data: URL
    let temp: URL
    let run: URL
    let port: Int
  }

  public let id: String
  public let name: String
  public let category: Category
  public let defaultPort: Int
  public let urlScheme: String?
  public var user: String?
  public var keys: [ServiceKey] = []
  let titleVersionParts: Int
  // note: the maker keeps one line only, so a newer version is always an update of the
  // installed one, whatever its number.
  public var hasOneLine = false
  let executable: String
  var stopSignal = SIGTERM
  var environment: [String: String] = [:]
  let arguments: @Sendable (Paths) -> [String]
  var setup: (@Sendable (Paths) -> ServiceSetup)?

  public static func == (first: ServiceKind, second: ServiceKind) -> Bool { first.id == second.id }

  public func line(of program: InstalledProgram) -> String { line(ofVersion: program.version) }

  public func pidFile(of program: InstalledProgram, in locations: Locations) -> URL {
    self == .apache
      ? WebServer.pidFile(in: locations)
      : locations.root.appending(path: "run/\(self == .nginx ? id : instance(program)).pid")
  }

  public func line(ofVersion version: String) -> String {
    version.split(separator: ".").prefix(titleVersionParts).joined(separator: ".")
  }

  public func isSameLine(_ first: String, _ second: String) -> Bool {
    hasOneLine || line(ofVersion: first) == line(ofVersion: second)
  }

  public func title(_ program: InstalledProgram) -> String { "\(name) \(line(of: program))" }

  public func instance(_ program: InstalledProgram) -> String { "\(id)-\(line(of: program))" }

  public func newestOfEachLine(_ entries: [CatalogEntry]) -> [CatalogEntry] {
    var newest: [String: CatalogEntry] = [:]
    for entry in entries where entry.name == id {
      let line = hasOneLine ? "" : line(ofVersion: entry.version)
      if let known = newest[line],
        known.version.compare(entry.version, options: .numeric) != .orderedAscending
      {
        continue
      }
      newest[line] = entry
    }
    return newest.values.sorted {
      $0.version.compare($1.version, options: .numeric) == .orderedDescending
    }
  }

  public func installed(in locations: Locations) -> [InstalledProgram] {
    Dictionary(
      locations.allInstalled(id).map { (hasOneLine ? "" : line(of: $0), $0) },
      uniquingKeysWith: { $1 }
    ).values.sorted { $0.version.compare($1.version, options: .numeric) == .orderedDescending }
  }

  // note: a server's folder, its log and its settings are named after its line, so they move
  // when a program with one line gets another number. What the new name has already stays.
  static func move(
    _ old: String, to new: String, in locations: Locations, defaults: UserDefaults
  ) {
    let files = FileManager.default
    try? files.moveItem(at: locations.service(old), to: locations.service(new))
    try? files.moveItem(
      at: locations.logs.appending(path: "\(old).log"),
      to: locations.logs.appending(path: "\(new).log"))
    let (before, now) = (old.replacing(".", with: "_"), new.replacing(".", with: "_"))
    for (name, value) in defaults.dictionaryRepresentation()
    where name.hasPrefix(before) && name.dropFirst(before.count).first?.isNumber == false {
      let key = now + name.dropFirst(before.count)
      if defaults.object(forKey: key) == nil { defaults.set(value, forKey: key) }
      defaults.removeObject(forKey: name)
    }
  }

  public func takeOverEarlierSettings(
    for program: InstalledProgram, in locations: Locations, defaults: UserDefaults
  ) {
    guard hasOneLine else { return }
    let folders = try? FileManager.default.contentsOfDirectory(
      atPath: locations.root.appending(path: "services").path)
    let names = (folders ?? []) + defaults.dictionaryRepresentation().keys
    let earlier = names.filter { $0.hasPrefix("\(id)-") }.map { name in
      let line = name.dropFirst(id.count + 1).prefix { $0.isNumber || "._".contains($0) }
      return "\(id)-" + line.split { "._".contains($0) }.joined(separator: ".")
    }
    for name in Set(earlier).subtracting([instance(program)])
      .sorted(by: { $0.compare($1, options: .numeric) == .orderedDescending })
    {
      Self.move(name, to: instance(program), in: locations, defaults: defaults)
    }
  }

  public var lowestPort: Int { self == .apache ? 1 : 1024 }

  public func port(in defaults: UserDefaults) -> Int {
    ServiceKind.port(named: "\(id)Port", in: defaults, default: defaultPort)
  }

  public func port(of program: InstalledProgram, in defaults: UserDefaults) -> Int {
    ServiceKind.port(
      named: Self.portKey(of: instance(program)), in: defaults, default: port(in: defaults))
  }

  public static func portKey(of instance: String) -> String {
    "\(instance.replacing(".", with: "_"))Port"
  }

  public static func port(named key: String, in defaults: UserDefaults, default port: Int) -> Int {
    let chosen = defaults.integer(forKey: key)
    return (1...65535).contains(chosen) ? chosen : port
  }

  public static func writePHPMyAdminConfig(
    _ servers: [(title: String, port: Int)], in locations: Locations
  ) throws {
    let folder = locations.service("phpmyadmin")
    try FileManager.default.createDirectory(
      at: folder.appending(path: "tmp"), withIntermediateDirectories: true)
    let quoted: (String) -> String = {
      "'\($0.replacing("\\", with: "\\\\").replacing("'", with: "\\'"))'"
    }
    let list = servers.enumerated().map { index, server in
      "$cfg['Servers'][\(index + 1)] = ['verbose' => \(quoted(server.title)), "
        + "'host' => '127.0.0.1', 'port' => \(server.port), 'auth_type' => 'config', "
        + "'user' => 'root', 'password' => '', 'AllowNoPassword' => true];"
    }
    let settings =
      [
        "<?php", "$cfg['VersionCheck'] = false;", "$cfg['SendErrorReports'] = 'never';",
        "$cfg['PmaNoRelation_DisableWarning'] = true;", "$cfg['ServerDefault'] = 1;",
      ] + list + [
        "foreach ($cfg['Servers'] as $number => $server) {",
        "    if ($socket = @fsockopen($server['host'], $server['port'], $code, $text, 0.2)) {",
        "        fclose($socket);", "        $cfg['ServerDefault'] = $number;", "        break;",
        "    }", "}",
      ]
    try Data((settings.joined(separator: "\n") + "\n").utf8).write(
      to: folder.appending(path: "config.inc.php"), options: .atomic)
  }

  public static func phpMyAdminURL(at address: String, server: Int, database: String? = nil)
    -> URL?
  {
    var link = URLComponents(string: "\(address)/index.php")
    link?.queryItems =
      [
        URLQueryItem(name: "route", value: database == nil ? "/" : "/database/structure"),
        URLQueryItem(name: "server", value: "\(server)"),
      ] + (database.map { [URLQueryItem(name: "db", value: $0)] } ?? [])
    return link?.url
  }

  public func connectionURL(port: Int) -> String? {
    urlScheme.map { "\($0)://\(user.map { "\($0)@" } ?? "")127.0.0.1:\(port)" }
  }

  // note: the common settings; the first choice is the server's own default and adds
  // nothing to its command. Everything else stays in the server's own files.
  public var options: [ServiceOption] {
    let megabytes = { (flag: String, sizes: [Int]) in
      sizes.map {
        (
          title: $0 >= 1024 ? localized("\($0 / 1024) GB") : localized("\($0) MB"),
          arguments: [flag + "\($0)M"]
        )
      }
    }
    switch self {
    case .mysql, .mariadb:
      return [
        ServiceOption(
          id: "largestQuery", title: localized("Largest query"),
          detail: localized(
            "The biggest statement or row the server takes, as when a dump is loaded."),
          choices: [(localized("Default"), [])]
            + megabytes("--max-allowed-packet=", [256, 1024])),
        ServiceOption(
          id: "strictMode", title: localized("Strict mode"),
          detail: localized(
            "Off lets through values an older site may rely on, such as a zero date."),
          choices: [
            (localized("On"), []), (localized("Off"), ["--sql-mode=NO_ENGINE_SUBSTITUTION"]),
          ]),
        ServiceOption(
          id: "memoryForData", title: localized("Memory for data"),
          detail: localized(
            """
            How much of the tables and indexes the server keeps in memory; a big database is \
            faster with more.
            """
          ),
          choices: [(localized("Default"), [])]
            + megabytes("--innodb-buffer-pool-size=", [512, 1024, 2048, 4096])),
        ServiceOption(
          id: "timeZone", title: localized("Time zone"),
          detail: localized(
            "The zone of NOW() and of the times a query shows; a live server is often on UTC."),
          choices: [(localized("System"), []), ("UTC", ["--default-time-zone=+00:00"])]),
      ]
    case .postgresql:
      return [
        ServiceOption(
          id: "connections", title: localized("Connections at once"),
          detail: localized("How many clients the server takes at the same time."),
          choices: [("100", [])] + [200, 500].map { ("\($0)", ["-c", "max_connections=\($0)"]) })
      ]
    case .valkey, .redis:
      return [
        ServiceOption(
          id: "memory", title: localized("Memory limit"),
          detail: localized("At the limit the store refuses new keys until some are removed."),
          choices: [(localized("None"), [])]
            + [256, 1024].map {
              ($0 >= 1024 ? localized("1 GB") : localized("256 MB"), ["--maxmemory", "\($0)mb"])
            })
      ]
    case .memcached:
      return [
        ServiceOption(
          id: "memory", title: localized("Memory"),
          detail: localized("At the limit the oldest entries make room for new ones."),
          choices: [(localized("64 MB"), [])]
            + [256, 1024].map {
              ($0 >= 1024 ? localized("1 GB") : localized("256 MB"), ["-m", "\($0)"])
            })
      ]
    case .mailpit:
      return [
        ServiceOption(
          id: "kept", title: localized("Caught mail kept"),
          detail: localized("Older messages are removed when there are more."),
          choices: [
            (localized("The newest 500"), []),
            (localized("The newest 5,000"), ["--max", "5000"]),
            (localized("Everything"), ["--max", "0"]),
          ])
      ]
    default:
      return []
    }
  }

  public func optionKey(_ option: ServiceOption, of program: InstalledProgram) -> String {
    "\(instance(program).replacing(".", with: "_"))_\(option.id)"
  }

  public func optionArguments(of program: InstalledProgram, in defaults: UserDefaults) -> [String] {
    options.flatMap { option in
      let chosen = defaults.integer(forKey: optionKey(option, of: program))
      return option.choices.indices.contains(chosen) ? option.choices[chosen].arguments : []
    }
  }

  // note: the server's arguments win over its file, so a choice is left out when the person's
  // own file names the same variable. The file is read again at each start.
  public func ownValue(
    of option: ServiceOption, for program: InstalledProgram, in locations: Locations
  ) -> String? {
    guard let argument = option.choices.flatMap(\.arguments).first else { return nil }
    return ownValue(ofArgument: argument, for: program, in: locations)
  }

  private func ownValue(
    ofArgument argument: String, for program: InstalledProgram, in locations: Locations
  ) -> String? {
    guard let file = extraSettings(of: program, in: locations),
      let text = try? String(contentsOf: file, encoding: .utf8)
    else { return nil }
    let named = { (line: Substring) in
      line.prefix { $0 != "=" }.trimmingCharacters(in: .whitespaces).lowercased()
        .replacing("-", with: "_").trimmingCharacters(in: ["_"]).replacing(/^loose_/, with: "")
    }
    let names = ["server", "mysqld"] + (self == .mariadb ? ["mariadb", "mariadbd"] : [])
    let groups = names + names.map { "\($0)-\(line(of: program))" }
    var (isOfServer, value) = (false, String?.none)
    for line in text.split(whereSeparator: \.isNewline) {
      if let section = line.firstMatch(of: /^\s*\[([^\]]+)\]/) {
        isOfServer = groups.contains(String(section.1))
      } else if isOfServer, named(line) == named(argument[...]) {
        value = line.prefix { $0 != "#" }.drop { $0 != "=" }.dropFirst()
          .trimmingCharacters(in: .whitespaces)
      }
    }
    return value
  }

  public func command(
    _ program: InstalledProgram, port: Int, in locations: Locations, extra: [String] = []
  ) -> ServiceCommand {
    let run = locations.root.appending(path: "run")
    let instance = instance(program)
    let paths = Paths(
      program: program.directory,
      data: locations.service(instance).appending(path: "data"),
      temp: locations.service(instance).appending(path: "tmp"),
      run: run, port: port)
    var command = ServiceCommand(
      executable: program.directory.appending(path: executable),
      arguments: arguments(paths) + extra,
      environment: environment,
      workingDirectory: paths.data,
      log: locations.logs.appending(path: "\(instance).log"),
      port: port,
      pidFile: pidFile(of: program, in: locations),
      stopSignal: stopSignal,
      setup: setup?(paths))
    command.temporaryFolder = paths.temp
    command.revivesAfter = .seconds(5)
    command.otherPorts = otherPort(for: port).map { [$0] } ?? []
    if self == .typesense, let health = URL(string: "http://127.0.0.1:\(port)/health") {
      command.isReady = {
        var request = URLRequest(url: health)
        request.timeoutInterval = 2
        let answer = try? await URLSession.shared.data(for: request).1 as? HTTPURLResponse
        return answer?.statusCode == 200
      }
    }
    if self == .postgresql {
      let asks = program.directory.appending(path: "bin/pg_isready").path
      command.isReady = {
        (try? Tool.run(asks, ["-q", "-h", "127.0.0.1", "-p", "\(port)", "-t", "2"])) != nil
      }
    }
    if extraSettings(of: program, in: locations) != nil {
      command.arguments = []
      command.startArguments = {
        arguments(paths)
          + extra.filter { ownValue(ofArgument: $0, for: program, in: locations) == nil }
      }
    }
    if self == .meilisearch {
      command.startArguments = {
        try Meilisearch.upgradeArguments(data: paths.data, version: program.version)
      }
    }
    return command
  }
}

extension ServiceKind {
  public static let valkey = ServiceKind(
    id: "valkey", name: "Valkey", category: .cache, defaultPort: 6379, urlScheme: "redis",
    titleVersionParts: 1, executable: "bin/valkey-server"
  ) { ["--port", "\($0.port)", "--bind", "127.0.0.1", "-::1", "--databases", "32"] }

  public static let redis = ServiceKind(
    id: "redis", name: "Redis®", category: .cache, defaultPort: 6380, urlScheme: "redis",
    titleVersionParts: 1, executable: "bin/redis-server"
  ) { ["--port", "\($0.port)", "--bind", "127.0.0.1", "-::1", "--databases", "32"] }

  public static let memcached = ServiceKind(
    id: "memcached", name: "Memcached", category: .cache, defaultPort: 11211, urlScheme: nil,
    titleVersionParts: 2, hasOneLine: true, executable: "bin/memcached"
  ) { ["-l", "127.0.0.1,::1", "-p", "\($0.port)", "-U", "0"] }

  public static let postgresql = ServiceKind(
    id: "postgresql", name: "PostgreSQL", category: .database, defaultPort: 5432,
    urlScheme: "postgres", user: "postgres", titleVersionParts: 1, executable: "bin/postgres",
    stopSignal: SIGINT,
    arguments: {
      [
        "-D", $0.data.path, "-p", "\($0.port)", "-c", "listen_addresses=127.0.0.1,::1",
        "-c", "unix_socket_directories=",
      ]
    },
    setup: {
      ServiceSetup(
        marker: $0.data.appending(path: "PG_VERSION"),
        executable: $0.program.appending(path: "bin/initdb"),
        arguments: [
          "-D", $0.data.path, "-U", "postgres", "--auth=trust", "-E", "UTF8",
          "--locale=en_US.UTF-8", "--locale-provider=icu", "--icu-locale=en-US",
          "--no-instructions",
        ])
    })

  public static let mysql = ServiceKind(
    id: "mysql", name: "MySQL", category: .database, defaultPort: 3306, urlScheme: "mysql",
    user: "root", titleVersionParts: 2, executable: "bin/mysqld",
    arguments: { mysqlArguments($0) + ["--mysqlx=OFF"] },
    setup: {
      ServiceSetup(
        marker: $0.data.appending(path: "mysql.ibd"),
        executable: $0.program.appending(path: "bin/mysqld"),
        arguments: mysqlArguments($0) + ["--initialize-insecure"])
    })

  public static let apache = ServiceKind(
    id: "httpd", name: "Apache", category: .webServer, defaultPort: 80, urlScheme: nil,
    titleVersionParts: 2, executable: "bin/httpd"
  ) { _ in [] }

  // note: nginx answers on one port of this Mac only; Apache passes its sites' requests on.
  public static let nginx = ServiceKind(
    id: "nginx", name: "nginx", category: .webServer, defaultPort: 8480, urlScheme: nil,
    titleVersionParts: 2, hasOneLine: true, executable: "sbin/nginx"
  ) { _ in [] }

  // note: MariaDB's default is 3307 so that it runs beside MySQL; a port setting per service
  // comes with Settings. MariaDB and MySQL each get their own temporary folder: at start each
  // deletes the other's temporary tables from a shared one. The first-start script breaks on a
  // temporary path with a space, so it gets a fresh folder from mktemp. The server is given a
  // key and a certificate of its own: without them it makes a 4096-bit key at every start, which
  // takes its encryption library up to seven seconds. Data that is there is known by the file
  // the first start's script ends with, which 10.11 still names after MySQL.
  public static let mariadb = ServiceKind(
    id: "mariadb", name: "MariaDB", category: .database, defaultPort: 3307, urlScheme: "mysql",
    user: "root", titleVersionParts: 2, executable: "bin/mariadbd",
    arguments: {
      [
        ownSettings($0), "--basedir=\($0.program.path)", "--datadir=\($0.data.path)",
        "--port=\($0.port)", "--bind-address=127.0.0.1,::1",
        "--socket=\($0.run.appending(path: "mariadb-\($0.port).sock").path)",
        "--tmpdir=\($0.temp.path)",
        "--ssl-key=\($0.data.appending(path: "server-key.pem").path)",
        "--ssl-cert=\($0.data.appending(path: "server-cert.pem").path)",
      ]
    },
    setup: {
      ServiceSetup(
        marker: $0.data.appending(path: "server-cert.pem"),
        executable: URL(filePath: "/bin/sh"),
        arguments: [
          "-c",
          "cd \"$1\" || exit 1; if [ ! -e \"$2/mariadb_upgrade_info\" ] "
            + "&& [ ! -e \"$2/mysql_upgrade_info\" ]; then "
            + "work=$(/usr/bin/mktemp -d) || exit 1; "
            + "TMPDIR=\"$work\" scripts/mariadb-install-db --no-defaults --basedir=. "
            + "--datadir=\"$2\" --auth-root-authentication-method=normal --skip-test-db; "
            + "status=$?; /bin/rm -r \"$work\"; [ $status = 0 ] || exit $status; fi; "
            + "umask 077; /usr/bin/openssl ecparam -genkey -name prime256v1 -noout "
            + "-out \"$2/server-key.pem\" && /usr/bin/openssl req -x509 -new "
            + "-key \"$2/server-key.pem\" -sha256 -days 36500 -subj /CN=localhost "
            + "-out \"$2/server-cert.pem\"",
          "sh", $0.program.path, $0.data.path,
        ])
    })

  public static let php = ServiceKind(
    id: "php", name: "PHP", category: .language, defaultPort: 9000, urlScheme: nil,
    titleVersionParts: 2, executable: "sbin/php-fpm"
  ) { _ in [] }

  public static let meilisearch = ServiceKind(
    id: "meilisearch", name: "Meilisearch", category: .store, defaultPort: 7700,
    urlScheme: "http", titleVersionParts: 1, executable: "bin/meilisearch"
  ) {
    [
      "--http-addr", "127.0.0.1:\($0.port)", "--no-analytics",
      "--db-path", $0.data.appending(path: "data.ms").path,
      "--dump-dir", $0.data.appending(path: "dumps").path,
      "--snapshot-dir", $0.data.appending(path: "snapshots").path,
    ]
  }

  // note: Typesense takes a second port for itself, the one below its own (8107 beside 8108,
  // as its maker has it); the key is the one its maker's guides use.
  public static let typesense = ServiceKind(
    id: "typesense", name: "Typesense", category: .store, defaultPort: 8108, urlScheme: "http",
    keys: [ServiceKey(id: "API key", value: "xyz")], titleVersionParts: 1,
    executable: "bin/typesense-server", environment: ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
  ) {
    [
      "--data-dir", $0.data.path, "--api-key", "xyz", "--api-address", "127.0.0.1",
      "--api-port", "\($0.port)", "--peering-address", "127.0.0.1",
      "--peering-port", "\($0.port - 1)",
    ]
  }

  public static let mongodb = ServiceKind(
    id: "mongodb", name: "MongoDB", category: .store, defaultPort: 27017, urlScheme: "mongodb",
    titleVersionParts: 1, executable: "bin/mongod"
  ) {
    [
      "--ipv6", "--bind_ip", "127.0.0.1,::1", "--port", "\($0.port)", "--dbpath", $0.data.path,
      "--nounixsocket",
    ]
  }

  // note: RustFS splits its folder argument at spaces, so the folder is named from the working
  // folder; its console page (all addresses, port 9001) and its update check are switched off.
  public static let rustfs = ServiceKind(
    id: "rustfs", name: "RustFS", category: .store, defaultPort: 9000, urlScheme: "http",
    keys: [
      ServiceKey(id: "Access key", value: "rustfsadmin"),
      ServiceKey(id: "Secret key", value: "rustfsadmin"),
      ServiceKey(id: "Region", value: "us-east-1"),
    ],
    titleVersionParts: 1, executable: "bin/rustfs",
    environment: ["RUSTFS_CONSOLE_ENABLE": "false", "RUSTFS_CHECK_UPDATE": "false"],
    arguments: {
      [
        "server", "--address", "127.0.0.1:\($0.port)", "--access-key", "rustfsadmin",
        "--secret-key", "rustfsadmin", "files",
      ]
    },
    setup: {
      ServiceSetup(
        marker: $0.data.appending(path: "files"), executable: URL(filePath: "/bin/mkdir"),
        arguments: ["-p", $0.data.appending(path: "files").path])
    })

  public static let all = [
    postgresql, mysql, mariadb, valkey, redis, memcached, meilisearch, typesense, mongodb, rustfs,
  ]

  // note: Mailpit's page and Typesense's own second port follow the service's port.
  public func otherPort(for port: Int) -> Int? {
    self == .mailpit ? Self.mailPagePort(forSMTP: port) : self == .typesense ? port - 1 : nil
  }

  public static func mailPagePort(forSMTP port: Int) -> Int {
    port + 7000 <= 65535 ? port + 7000 : port - 7000
  }

  public static func mailCommand(_ program: InstalledProgram, port: Int) -> String {
    let path = program.directory.appending(path: mailpit.executable).path
    return "'\(path.replacing("'", with: "'\\''"))' sendmail -S 127.0.0.1:\(port) -t -i"
  }

  public static let mailpit = ServiceKind(
    id: "mailpit", name: "Mailpit", category: .tool, defaultPort: 1025, urlScheme: "smtp",
    titleVersionParts: 1, executable: "bin/mailpit"
  ) {
    [
      "--smtp", "127.0.0.1:\($0.port)", "--listen", "127.0.0.1:\(mailPagePort(forSMTP: $0.port))",
      "--database", $0.data.appending(path: "mailpit.db").path, "--disable-version-check",
    ]
  }

  // note: pgweb runs with sessions: the app connects a session to one database and opens the
  // page with that session, so each browser tab has its own server and database.
  public static let pgweb = ServiceKind(
    id: "pgweb", name: "pgweb", category: .tool, defaultPort: 8081, urlScheme: nil,
    titleVersionParts: 2, hasOneLine: true, executable: "bin/pgweb"
  ) {
    [
      "--sessions", "--skip-open", "--no-ssh", "--bind", "127.0.0.1", "--listen", "\($0.port)",
      "--bookmarks-dir", $0.data.appending(path: "bookmarks").path,
      "--queries-dir", $0.data.appending(path: "queries").path,
    ]
  }

  public static func pgwebConnection(port: Int, database: String?) -> String {
    "postgres://postgres@127.0.0.1:\(port)/\(database ?? "postgres")?sslmode=disable"
  }

  public static let tools = [mailpit, pgweb]

  public func pagePort(forPort port: Int) -> Int? {
    self == .mailpit ? ServiceKind.mailPagePort(forSMTP: port) : self == .pgweb ? port : nil
  }

  public static let composer = ServiceKind(
    id: "composer", name: "Composer", category: .tool, defaultPort: 0, urlScheme: nil,
    titleVersionParts: 1, executable: "composer.phar"
  ) { _ in [] }

  public static let node = ServiceKind(
    id: "node", name: "Node.js", category: .language, defaultPort: 0, urlScheme: nil,
    titleVersionParts: 1, executable: "bin/node"
  ) { _ in [] }

  static func runtime(
    _ id: String, _ name: String, parts: Int, hasOneLine: Bool = false, _ program: String
  ) -> ServiceKind {
    ServiceKind(
      id: id, name: name, category: .language, defaultPort: 0, urlScheme: nil,
      titleVersionParts: parts, hasOneLine: hasOneLine, executable: program
    ) { _ in [] }
  }

  public static let go = runtime("go", "Go", parts: 2, "bin/go")
  public static let rust = runtime("rust", "Rust", parts: 2, hasOneLine: true, "bin/cargo")
  public static let bun = runtime("bun", "Bun", parts: 1, "bin/bun")
  public static let deno = runtime("deno", "Deno", parts: 1, "bin/deno")
  public static let pnpm = runtime("pnpm", "pnpm", parts: 1, "bin/pnpm")
  public static let uv = runtime("uv", "uv", parts: 2, hasOneLine: true, "bin/uv")
  public static let java = runtime("java", "Java", parts: 1, "bin/java")
  public static let dotnet = runtime("dotnet", ".NET", parts: 1, "dotnet")
  public static let python = runtime("python", "Python", parts: 2, "bin/python3")
  public static let ruby = runtime("ruby", "Ruby", parts: 2, "bin/ruby")
  public static let erlang = runtime("erlang", "Erlang", parts: 1, "bin/erl")
  public static let elixir = runtime("elixir", "Elixir", parts: 2, hasOneLine: true, "bin/elixir")
  public static let laravel = runtime(
    "laravel", "Laravel CLI", parts: 2, hasOneLine: true, "bin/laravel")

  // note: the languages that come as one folder of programs; each gives Terminal its commands
  // and, where the program asks for it, a variable that names its own folder. Usage reports
  // to the makers are switched off. A language with a version file keeps several lines:
  // each line has numbered commands, and the plain ones follow that file in a project.
  public static let runtimes:
    [(kind: ServiceKind, commands: [String], home: String?, versionFile: String?)] = [
      (go, ["bin/go", "bin/gofmt"], "GOROOT", nil),
      (rust, ["bin/cargo", "bin/rustc", "bin/rustdoc", "bin/rustfmt"], nil, nil),
      (bun, ["bin/bun", "bin/bunx"], nil, nil),
      (deno, ["bin/deno"], nil, nil),
      (pnpm, ["bin/pnpm"], nil, nil),
      (uv, ["bin/uv", "bin/uvx"], nil, nil),
      (java, ["bin/java", "bin/javac", "bin/jar", "bin/jshell"], "JAVA_HOME", nil),
      (dotnet, ["dotnet"], "DOTNET_ROOT", nil),
      (python, ["bin/python3", "bin/python", "bin/pip3", "bin/pip"], nil, ".python-version"),
      (ruby, ["bin/ruby", "bin/gem", "bin/bundle", "bin/irb", "bin/rake"], nil, ".ruby-version"),
      (erlang, ["bin/erl", "bin/erlc", "bin/escript"], nil, nil),
      (elixir, ["bin/elixir", "bin/mix", "bin/iex"], nil, nil),
      (laravel, ["bin/laravel"], nil, nil),
    ]

  public static let adminer = ServiceKind(
    id: "adminer", name: "Adminer", category: .tool, defaultPort: 443, urlScheme: nil,
    titleVersionParts: 1, executable: "adminer.php"
  ) { _ in [] }

  public static let phpMyAdmin = ServiceKind(
    id: "phpmyadmin", name: "phpMyAdmin", category: .tool, defaultPort: 443, urlScheme: nil,
    titleVersionParts: 1, executable: "index.php"
  ) { _ in [] }

  public static let phpCacheAdmin = ServiceKind(
    id: "phpcacheadmin", name: "phpCacheAdmin", category: .tool, defaultPort: 443, urlScheme: nil,
    titleVersionParts: 1, executable: "index.php"
  ) { _ in [] }

  // note: phpCacheAdmin reads these as its settings; its own files go to the data folder, and
  // its notice about a missing sign-in is off because only this Mac reaches the page. It
  // answers at its own names only, as its maker recommends for a page without a sign-in.
  public static func cacheAdminSettings(
    _ servers: [(kind: ServiceKind, title: String, port: Int)], names: [String],
    in locations: Locations
  ) -> [String: String] {
    let folder = locations.service("phpcacheadmin").appending(path: "tmp")
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    var settings = [
      "PCA_AUTHWARNING": "false", "PCA_TMPDIR": folder.path,
      "PCA_ALLOWEDHOSTS": "[\(names.map { "\"\($0)\"" }.joined(separator: ","))]",
      "PCA_METRICSDIR": folder.appending(path: "metrics").path,
      "PCA_TWIGCACHE": folder.appending(path: "twig").path,
    ]
    for (group, kinds) in [("REDIS", [valkey, redis]), ("MEMCACHED", [memcached])] {
      for (index, server) in servers.filter({ kinds.contains($0.kind) }).enumerated() {
        settings["PCA_\(group)_\(index)_NAME"] = server.title
        settings["PCA_\(group)_\(index)_HOST"] = "127.0.0.1"
        settings["PCA_\(group)_\(index)_PORT"] = "\(server.port)"
      }
    }
    return settings
  }

  // note: a MySQL or MariaDB server reads the person's own file, when there is one, as its
  // only settings file; the arguments after it win, so the port, the folders and "this Mac
  // only" stay the app's. The file is beside the data folder, never in it.
  public func extraSettings(of program: InstalledProgram, in locations: Locations) -> URL? {
    guard self == .mysql || self == .mariadb else { return nil }
    return locations.service(instance(program)).appending(path: Self.ownSettingsName)
  }

  public static let ownSettingsName = "my-extra.cnf"

  private static func ownSettings(_ paths: Paths) -> String {
    let file = paths.data.deletingLastPathComponent().appending(path: ownSettingsName)
    return FileManager.default.fileExists(atPath: file.path)
      ? "--defaults-file=\(file.path)" : "--no-defaults"
  }

  private static func mysqlArguments(_ paths: Paths) -> [String] {
    [
      ownSettings(paths), "--basedir=\(paths.program.path)", "--datadir=\(paths.data.path)",
      "--port=\(paths.port)", "--bind-address=127.0.0.1,::1",
      "--socket=\(paths.run.appending(path: "mysql-\(paths.port).sock").path)",
      "--tmpdir=\(paths.temp.path)", "--disable-log-bin",
    ]
  }

  public static func socket(of kind: ServiceKind, port: Int, in locations: Locations) -> URL {
    locations.root.appending(path: "run/\(kind.id)-\(port).sock")
  }
}
