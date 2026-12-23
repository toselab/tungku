import Foundation

public struct DatabaseProblem: LocalizedError, Equatable {
  public let message: String
  public var errorDescription: String? { message }
}

public struct Database: Sendable {
  public let kind: ServiceKind
  public let program: InstalledProgram
  public let port: Int

  public init?(kind: ServiceKind, program: InstalledProgram, port: Int) {
    guard kind.category == .database || kind == .mongodb else { return nil }
    self.kind = kind
    self.program = program
    self.port = port
  }

  // note: MongoDB's rule for a name (none of /\. "$, under 64 bytes), without the star that
  // mongorestore reads as a pattern, the quote that would end the name in a mongosh script, a
  // leading hyphen and anything that is no printed character.
  public static func isValidMongoName(_ name: String) -> Bool {
    !name.isEmpty && name.utf8.count < 64 && !name.hasPrefix("-")
      && name.unicodeScalars.allSatisfy {
        !"/\\. \"$*'".unicodeScalars.contains($0) && $0.value > 32 && $0.value != 127
      }
  }

  public static func isValidName(_ name: String) -> Bool {
    name.wholeMatch(of: /[A-Za-z_][A-Za-z0-9_]{0,62}/) != nil
  }

  // note: MongoDB is here for three things only: the names of its databases, a save and a
  // restore (mongodump and mongorestore of MongoDB Database Tools, packed with the server). It
  // makes a database at the first write, so nothing here makes one, loads SQL or adds a user.
  public var isSQL: Bool { kind != .mongodb }

  public var backupSuffix: String { isSQL ? ".sql.gz" : ".archive.gz" }

  public func accepts(_ name: String) -> Bool {
    isSQL ? Database.isValidName(name) : Database.isValidMongoName(name)
  }

  private var isPostgres: Bool { kind == .postgresql }

  private var mongo: [String] { ["--quiet", "--host", "127.0.0.1", "--port", "\(port)"] }

  private func askMongo(_ script: String) throws -> String {
    let home = FileManager.default.temporaryDirectory.appending(path: "mongosh-home")
    let settings = home.appending(path: ".mongodb/mongosh")
    try FileManager.default.createDirectory(at: settings, withIntermediateDirectories: true)
    try Data(#"{"enableTelemetry":false}"#.utf8).write(to: settings.appending(path: "config"))
    return try Tool.run(
      tool("mongosh"), mongo + ["--norc", "--eval", script], environment: ["HOME": home.path])
  }

  private func sqlOnly() throws {
    if !isSQL {
      throw DatabaseProblem(message: localized("\(kind.name) has no such task here."))
    }
  }

  private func tool(_ name: String) -> String {
    program.directory.appending(path: "bin/\(name)").path
  }

  private var client: [String] {
    isPostgres
      ? [tool("psql"), "-X", "-h", "127.0.0.1", "-p", "\(port)", "-U", "postgres"]
      : [
        tool(kind.id), "--no-defaults", "--protocol=TCP", "-h", "127.0.0.1", "-P", "\(port)",
        "-u", "root",
      ] + (kind == .mariadb ? ["--skip-ssl"] : [])
  }

  private func checked(_ names: String...) throws {
    for name in names where !accepts(name) {
      throw DatabaseProblem(
        message: isSQL
          ? localized(
            """
            \(name) is not a usable name: use at most 63 letters, digits and \
            underscores, not a digit first.
            """)
          : localized(
            """
            \(name) is not a usable name: use at most 63 letters, digits and \
            underscores or hyphens.
            """))
    }
  }

  @discardableResult
  private func run(_ statement: String) throws -> String {
    let query =
      isPostgres
      ? ["-v", "ON_ERROR_STOP=1", "-d", "postgres", "-Atc", statement] : ["-N", "-e", statement]
    return try Tool.run(client[0], Array(client.dropFirst()) + query)
  }

  public func names() throws -> [String] {
    let hidden: Set = [
      "information_schema", "mysql", "performance_schema", "sys", "postgres", "admin", "config",
      "local",
    ]
    let listed =
      isSQL
      ? try run(
        isPostgres ? "SELECT datname FROM pg_database WHERE NOT datistemplate" : "SHOW DATABASES")
      : try askMongo(
        "db.adminCommand({listDatabases: 1, nameOnly: true}).databases"
          + ".forEach(found => print(found.name))")
    return listed.split(separator: "\n").map(String.init).filter { !hidden.contains($0) }.sorted()
  }

  public func create(_ name: String) throws {
    try sqlOnly()
    try checked(name)
    try run(isPostgres ? "CREATE DATABASE \"\(name)\"" : "CREATE DATABASE `\(name)`")
  }

  // note: every server here answers this Mac only and asks for no password, so a PostgreSQL
  // user is made a superuser: it then reads tables a dump created as another user.
  public func addUser(_ user: String, password: String, for database: String) throws {
    try sqlOnly()
    try checked(user, database)
    if user == kind.user {
      throw DatabaseProblem(
        message: localized(
          "\(user) is the user \(kind.name) is managed with here; it keeps no password."))
    }
    let secret = password.replacing("\\", with: isPostgres ? "\\" : "\\\\")
      .replacing("'", with: "''")
    if isPostgres {
      try run(
        "DO $$ BEGIN CREATE ROLE \"\(user)\" LOGIN; EXCEPTION WHEN duplicate_object THEN NULL; "
          + "END $$; ALTER ROLE \"\(user)\" LOGIN SUPERUSER PASSWORD '\(secret)'; "
          + "ALTER DATABASE \"\(database)\" OWNER TO \"\(user)\"")
    } else {
      try run(
        ["localhost", "%"].map {
          "CREATE USER IF NOT EXISTS '\(user)'@'\($0)'; "
            + "ALTER USER '\(user)'@'\($0)' IDENTIFIED BY '\(secret)'; "
            + "GRANT ALL PRIVILEGES ON `\(database)`.* TO '\(user)'@'\($0)';"
        }.joined(separator: " "))
    }
  }

  public func load(_ dump: URL, into name: String) throws {
    try sqlOnly()
    try checked(name)
    let target = isPostgres ? ["-v", "ON_ERROR_STOP=1", "-q", "-d", name] : [name]
    try Tool.run(
      "/bin/bash",
      [
        "-c",
        "set -o pipefail; if [[ \"$1\" == *.gz ]]; then /usr/bin/gzip -dc \"$1\"; "
          + "else /bin/cat \"$1\"; fi | \"${@:2}\"",
        "bash", dump.path,
      ] + client + target)
  }

  // note: a restore replaces the whole database: it is dropped, made again and loaded, so
  // tables added after the backup are gone too. The caller saves the present state first.
  public func restore(_ dump: URL, into name: String) throws {
    try checked(name)
    guard isSQL else {
      _ = try askMongo("db.getSiblingDB('\(name)').dropDatabase()")
      try Tool.run(
        tool("mongorestore"),
        mongo + ["--gzip", "--archive=\(dump.path)", "--nsInclude=\(name).*", "--drop"])
      return
    }
    try delete(name)
    try create(name)
    try load(dump, into: name)
  }

  public func delete(_ name: String) throws {
    try sqlOnly()
    try checked(name)
    try run(
      isPostgres
        ? "DROP DATABASE IF EXISTS \"\(name)\" WITH (FORCE)" : "DROP DATABASE IF EXISTS `\(name)`")
  }

  public func save(_ name: String, to file: URL) throws {
    try checked(name)
    guard isSQL else {
      let partial = file.path + ".partial"
      do {
        try Tool.run(
          tool("mongodump"), mongo + ["--db=\(name)", "--gzip", "--archive=\(partial)"])
        try? FileManager.default.removeItem(at: file)
        try FileManager.default.moveItem(atPath: partial, toPath: file.path)
      } catch {
        try? FileManager.default.removeItem(atPath: partial)
        throw error
      }
      return
    }
    let connection = Array(client.dropFirst())
    let dump =
      isPostgres
      ? [tool("pg_dump")] + connection.dropFirst() + ["-d", name]
      : [tool(kind == .mysql ? "mysqldump" : "mariadb-dump")] + connection
        + ["--single-transaction", "--routines", "--triggers"]
        + (kind == .mysql ? ["--set-gtid-purged=OFF"] : []) + [name]
    try Tool.run(
      "/bin/bash",
      [
        "-c",
        "set -o pipefail; if \"${@:2}\" | /usr/bin/gzip > \"$1.partial\"; "
          + "then /bin/mv -f \"$1.partial\" \"$1\"; "
          + "else status=$?; /bin/rm -f \"$1.partial\"; exit $status; fi",
        "bash", file.path,
      ] + dump)
  }
}
