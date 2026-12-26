import Foundation

public struct PHPOptions: Sendable, Equatable, Codable {
  public var uploadMegabytes = 256
  public var memoryMegabytes = 512
  public var longestRequestSeconds = 120
  public var showsErrors = true
  public var usesXdebug = false
  public var mysqlSocket: URL?
  public var mailCommand: String?
  public var extensionsOff: [String: [String]]?
  public var extensionsOn: [String: [String]]?
  public var traceFolder: URL?
  public var tracedSites: Set<String>?

  private enum CodingKeys: String, CodingKey {
    case uploadMegabytes, memoryMegabytes, longestRequestSeconds, showsErrors, usesXdebug
    case mysqlSocket, mailCommand, extensionsOff, extensionsOn
  }

  public init() {}

  // note: the five of `PHP.switchable` are on until switched off; every other loadable
  // extension is off until switched on.
  public func uses(_ name: String, in line: String) -> Bool {
    PHP.switchable.contains(name)
      ? extensionsOff?[line]?.contains(name) != true
      : extensionsOn?[line]?.contains(name) == true
  }

  public mutating func set(_ name: String, on: Bool, in line: String) {
    let atFirst = PHP.switchable.contains(name)
    var all = (atFirst ? extensionsOff : extensionsOn) ?? [:]
    var named = Set(all[line] ?? [])
    if on == atFirst { named.remove(name) } else { named.insert(name) }
    all[line] = named.isEmpty ? nil : named.sorted()
    if atFirst {
      extensionsOff = all.isEmpty ? nil : all
    } else {
      extensionsOn = all.isEmpty ? nil : all
    }
  }
}

public enum PHP {
  public static func lines(in locations: Locations) -> [String: InstalledProgram] {
    Dictionary(
      locations.allInstalled("php").map { (line(of: $0), $0) }, uniquingKeysWith: { $1 })
  }

  // note: the app's own tools (Adminer, phpMyAdmin, phpCacheAdmin) run on the newest line that
  // lacks no extension and has none as a pre-release: a line that young is the one the tools'
  // makers have tried least. With no such line they run on the newest.
  public static func toolLine(in locations: Locations) -> String? {
    let newestFirst = lines(in: locations).sorted {
      $0.key.compare($1.key, options: .numeric) == .orderedDescending
    }
    let whole = newestFirst.first {
      extensionNote(line: $0.key, extensions: extensions(of: $0.value)) == nil
    }
    return (whole ?? newestFirst.first)?.key
  }

  public static func line(of program: InstalledProgram) -> String {
    ServiceKind.php.line(of: program)
  }

  public static func port(of line: String, base: Int) -> Int {
    let parts = line.split(separator: ".").compactMap { Int($0) }
    return base + (parts.first ?? 0) * 10 + (parts.dropFirst().first ?? 0)
  }

  static func instance(of line: String, in locations: Locations) -> URL {
    locations.service("php-\(line)")
  }

  // note: these lines carry a PCRE2 whose JIT compiler crashes on Apple silicon in an ordinary
  // preg_replace (GHSA-43gg, measured 2026-12-25); a line leaves the list when its maker's
  // release carries the fix.
  public static let linesWithoutPatternJIT = ["8.3", "8.4", "8.5", "8.6"]

  public static let switchable = ["opcache", "apcu", "imagick", "redis", "memcached"]

  public static func loadable(_ program: InstalledProgram) -> Set<String> {
    let files = FileManager.default
    let extensions = program.directory.appending(path: "lib/php/extensions")
    let folder = (try? files.contentsOfDirectory(atPath: extensions.path))?.sorted().last
    let found = folder.flatMap {
      try? files.contentsOfDirectory(atPath: extensions.appending(path: $0).path)
    }
    return Set((found ?? []).filter { $0.hasSuffix(".so") }.map { String($0.dropLast(3)) })
  }

  public static func switchable(of program: InstalledProgram) -> [String] {
    let found = loadable(program).subtracting(["xdebug"])
    return switchable.filter { $0 == "opcache" || found.contains($0) }
      + found.subtracting(switchable).sorted()
  }

  public static let extensionNames = [
    "opcache": "OPcache", "apcu": "APCu", "imagick": "Imagick", "redis": "Redis",
    "memcached": "Memcached", "xdebug": "Xdebug", "pcov": "PCOV", "msgpack": "MessagePack",
    "excimer": "Excimer", "xhprof": "XHProf", "uuid": "UUID", "yaml": "YAML",
    "zstd": "Zstandard", "mailparse": "Mailparse", "ds": "Data Structures",
    "mongodb": "MongoDB", "swoole": "Swoole", "opentelemetry": "OpenTelemetry", "ast": "AST",
    "protobuf": "Protobuf",
  ]

  // note: what a PHP line lacks or has only as its maker's pre-release, as a sentence for the
  // PHP page and the Add Language list; nil when the line has every extension as a release.
  public static func extensionNote(line: String, extensions: [String: String]) -> String? {
    let all = switchable.dropFirst() + ["xdebug"]
    let name = { (id: String) in extensionNames[id] ?? id }
    let missing = all.filter { extensions[$0] == nil }.map(name)
    let early = all.compactMap { id in
      extensions[id].flatMap { $0.contains(where: \.isLetter) ? "\(name(id)) \($0)" : nil }
    }
    let parts =
      (missing.isEmpty
        ? [] : [localized("Not yet made for PHP \(line): \(missing.formatted()).")])
      + (early.isEmpty
        ? []
        : [
          early.count == 1
            ? localized("\(early.formatted()) is its maker's pre-release.")
            : localized("\(early.formatted()) are their makers' pre-releases.")
        ])
    return parts.isEmpty ? nil : parts.joined(separator: " ")
  }

  public static func extensions(of program: InstalledProgram) -> [String: String] {
    struct Info: Decodable { let extensions: [String: String] }
    let named =
      (try? Data(contentsOf: program.directory.appending(path: "BUILD-INFO.json")))
      .flatMap { try? JSONDecoder().decode(Info.self, from: $0) }?.extensions ?? [:]
    return Dictionary(uniqueKeysWithValues: loadable(program).map { ($0, named[$0] ?? "") })
  }

  public static func extraSettings(of line: String, in locations: Locations) -> URL {
    instance(of: line, in: locations).appending(path: "php-extra.ini")
  }

  // note: the numbers are the same for every PHP version; each version has its own switches
  // for the extensions and its own php-extra.ini, whose lines come last and so win. Values per
  // site come later. Xdebug wakes only for a request that asks for it.
  static func settings(
    _ program: InstalledProgram, line: String, locations: Locations, options: PHPOptions
  ) -> String {
    let files = FileManager.default
    let extensions = program.directory.appending(path: "lib/php/extensions")
    let folder = (try? files.contentsOfDirectory(atPath: extensions.path))?.sorted().last
      .map { extensions.appending(path: $0) }
    let loadable = Set((folder.flatMap { try? files.contentsOfDirectory(atPath: $0.path) }) ?? [])
    var lines = [
      "display_errors = \(options.showsErrors ? "On" : "Off")",
      "display_startup_errors = \(options.showsErrors ? "On" : "Off")",
      "error_reporting = E_ALL",
      "log_errors = On",
      "error_log = \(Apache.quoted(locations.logs.appending(path: "php-\(line).log").path))",
      "expose_php = Off",
      "memory_limit = \(options.memoryMegabytes)M",
      "upload_max_filesize = \(options.uploadMegabytes)M",
      "post_max_size = \(options.uploadMegabytes)M",
      "max_execution_time = \(options.longestRequestSeconds)",
      "date.timezone = \(Apache.quoted(TimeZone.current.identifier))",
      "session.save_path = \(Apache.quoted(sessions(of: line, in: locations).path))",
      "opcache.revalidate_freq = 0",
      "opcache.interned_strings_buffer = 32",
      "opcache.memory_consumption = 512",
      "opcache.max_accelerated_files = 100000",
    ]
    if linesWithoutPatternJIT.contains(line) { lines.append("pcre.jit = 0") }
    if let folder { lines.append("extension_dir = \(Apache.quoted(folder.path))") }
    if let roots = CertificateAuthority(folder: locations.root.appending(path: "certs"))
      .writeRoots()
    {
      lines.append("openssl.cafile = \(Apache.quoted(roots.path))")
    }
    let wanted = switchable(of: program).filter {
      loadable.contains("\($0).so") && options.uses($0, in: line)
    }
    lines += wanted.map { "\($0 == "opcache" ? "zend_extension" : "extension") = \($0)" }
    if !options.uses("opcache", in: line) { lines.append("opcache.enable = 0") }
    let modes =
      (options.usesXdebug ? ["debug"] : []) + (options.traceFolder == nil ? [] : ["trace"])
    if !modes.isEmpty, loadable.contains("xdebug.so") {
      lines += [
        "zend_extension = xdebug", "xdebug.mode = \(modes.joined(separator: ","))",
        "xdebug.start_with_request = trigger",
        "xdebug.client_host = 127.0.0.1", "xdebug.client_port = 9003", "xdebug.log_level = 0",
      ]
      lines += options.traceFolder.map(RequestTrace.settings) ?? []
    }
    if let mysqlSocket = options.mysqlSocket {
      let socket = Apache.quoted(mysqlSocket.path)
      lines += ["mysqli.default_socket = \(socket)", "pdo_mysql.default_socket = \(socket)"]
    }
    if let mailCommand = options.mailCommand {
      lines.append("sendmail_path = \(Apache.quoted(mailCommand))")
    }
    let extra = try? String(contentsOf: extraSettings(of: line, in: locations), encoding: .utf8)
    return (lines + (extra.map { [$0] } ?? [])).joined(separator: "\n") + "\n"
  }

  static func pool(line: String, port: Int, locations: Locations) -> String {
    """
    [global]
    error_log = \(Apache.quoted(locations.logs.appending(path: "php-\(line)-fpm.log").path))
    daemonize = no

    [www]
    listen = 127.0.0.1:\(port)
    listen.allowed_clients = 127.0.0.1
    pm = ondemand
    pm.max_children = 24
    pm.process_idle_timeout = 120s
    catch_workers_output = yes
    decorate_workers_output = no
    clear_env = no

    """
  }

  // note: a site's PHP errors go to a file of its own: php-fpm takes the value with each
  // request. What PHP says in Terminal and in a site's commands stays in the line's file.
  public static func log(of site: Site, in logs: URL) -> URL {
    logs.appending(path: "site-\(site.name)-php.log")
  }

  static func sessions(of line: String, in locations: Locations) -> URL {
    instance(of: line, in: locations).appending(path: "sessions")
  }

  static func write(
    _ program: InstalledProgram, line: String, port: Int, locations: Locations,
    options: PHPOptions
  ) throws -> Bool {
    let instance = instance(of: line, in: locations)
    try FileManager.default.createDirectory(
      at: sessions(of: line, in: locations), withIntermediateDirectories: true)
    var changed = false
    for (name, text) in [
      ("php.ini", settings(program, line: line, locations: locations, options: options)),
      ("php-fpm.conf", pool(line: line, port: port, locations: locations)),
      (keySettings, keyDefaults),
    ] where (try? String(contentsOf: instance.appending(path: name), encoding: .utf8)) != text {
      try text.write(to: instance.appending(path: name), atomically: true, encoding: .utf8)
      changed = true
    }
    return changed
  }

  // note: a PHP process that forks (every php-fpm worker) can crash at its first use of a
  // system library that logs, such as SQLite: seen in one start in four on macOS 26. With the
  // system's activity tracing off for PHP it does not happen (0 of 310 tries on 2026-12-16).
  static let withoutTracing = ["OS_ACTIVITY_MODE": "disable"]

  // note: PHP's OpenSSL reads /etc/ssl/openssl.cnf, where macOS leaves out the key length and
  // the sections v3_ca, v3_req and usr_cert, so openssl_pkey_new() without a length fails.
  // OPENSSL_CONF names this file with the request settings of OpenSSL's own openssl.cnf, without
  // its example names; a file inside PHP's archive at its next build would replace it.
  static let keySettings = "openssl.cnf"
  static let keyDefaults = """
    [ req ]
    default_bits = 2048
    default_md = sha256
    distinguished_name = req_distinguished_name
    x509_extensions = v3_ca
    string_mask = utf8only

    [ req_distinguished_name ]

    [ usr_cert ]
    basicConstraints = CA:FALSE
    subjectKeyIdentifier = hash
    authorityKeyIdentifier = keyid,issuer

    [ v3_req ]
    basicConstraints = CA:FALSE
    keyUsage = nonRepudiation, digitalSignature, keyEncipherment

    [ v3_ca ]
    subjectKeyIdentifier = hash
    authorityKeyIdentifier = keyid:always,issuer
    basicConstraints = critical,CA:true

    """

  static func command(
    _ program: InstalledProgram, line: String, port: Int, locations: Locations
  ) -> ServiceCommand {
    let instance = instance(of: line, in: locations)
    var command = ServiceCommand(
      executable: program.directory.appending(path: "sbin/php-fpm"),
      arguments: [
        "--nodaemonize", "-p", instance.path, "-y", instance.appending(path: "php-fpm.conf").path,
        "-c", instance.appending(path: "php.ini").path,
      ],
      environment: withoutTracing.merging([
        "OPENSSL_CONF": instance.appending(path: keySettings).path,
        "PATH": Launchers.path(in: locations),
      ]) { $1 }, workingDirectory: instance,
      log: locations.logs.appending(path: "php-\(line)-fpm.log"),
      port: port,
      pidFile: locations.root.appending(path: "run/php-\(line).pid"))
    command.revivesAfter = .seconds(5)
    return command
  }
}
