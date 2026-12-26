import Foundation
import Testing

@testable import Core

@Suite struct ConnectionsTests {
  @Test func valuesForADotEnvFile() {
    #expect(
      Connections.database(.postgresql, port: 5432, name: "shop")
        == [
          "DB_CONNECTION=pgsql", "DB_HOST=127.0.0.1", "DB_PORT=5432", "DB_DATABASE=shop",
          "DB_USERNAME=postgres", "DB_PASSWORD=",
          "DATABASE_URL=postgresql://postgres@127.0.0.1:5432/shop",
        ])
    #expect(Connections.database(.mariadb, port: 3307, name: "a").first == "DB_CONNECTION=mariadb")
    #expect(
      Connections.database(.mysql, port: 3306, name: "a").last
        == "DATABASE_URL=mysql://root@127.0.0.1:3306/a")
    #expect(Connections.mail(port: 1025).contains("MAILER_DSN=smtp://127.0.0.1:1025"))
    #expect(Connections.cache(.valkey, port: 6379).contains("REDIS_PORT=6379"))
    #expect(
      Connections.cache(.valkey, port: 6379, number: 3).suffix(2) == [
        "REDIS_DB=3", "REDIS_URL=redis://127.0.0.1:6379/3",
      ])
    #expect(
      Connections.cache(.redis, port: 6380, number: 3, ownCacheDatabase: true) == [
        "REDIS_HOST=127.0.0.1", "REDIS_PORT=6380", "REDIS_DB=3", "REDIS_CACHE_DB=19",
      ])
    #expect(
      Connections.cache(.memcached, port: 11211) == [
        "MEMCACHED_HOST=127.0.0.1", "MEMCACHED_PORT=11211",
      ])
    #expect(Connections.databaseName(for: "my-shop") == "my_shop")
    #expect(Connections.databaseName(for: "2fast") == "db_2fast")
    #expect(Database.isValidName(Connections.databaseName(for: "9-lives")))
  }

  @Test func valuesOfTheStores() {
    #expect(
      Connections.store(.meilisearch, port: 7700, database: "shop")
        == ["MEILISEARCH_HOST=http://127.0.0.1:7700"])
    #expect(
      Connections.store(.typesense, port: 8108, database: "shop") == [
        "TYPESENSE_HOST=127.0.0.1", "TYPESENSE_PORT=8108", "TYPESENSE_PROTOCOL=http",
        "TYPESENSE_API_KEY=xyz",
      ])
    #expect(
      Connections.store(.mongodb, port: 27017, database: "shop")
        == ["MONGODB_URI=mongodb://127.0.0.1:27017", "MONGODB_DATABASE=shop"])
    #expect(
      Connections.store(.rustfs, port: 9000, database: "shop") == [
        "AWS_ACCESS_KEY_ID=rustfsadmin", "AWS_SECRET_ACCESS_KEY=rustfsadmin",
        "AWS_DEFAULT_REGION=us-east-1", "AWS_ENDPOINT=http://127.0.0.1:9000",
        "AWS_USE_PATH_STYLE_ENDPOINT=true",
      ])
    #expect(Connections.store(.valkey, port: 6379, database: "shop").isEmpty)
    let all = [ServiceKind.meilisearch, .typesense, .mongodb, .rustfs].flatMap {
      Connections.store($0, port: 1, database: "shop")
    }
    for never in ["SCOUT_DRIVER", "FILESYSTEM_DISK", "AWS_BUCKET", "MEILISEARCH_KEY"] {
      #expect(!all.contains { $0.hasPrefix("\(never)=") })
    }
  }

  @Test func theDatabaseASitesOwnDotEnvFileNames() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "c e \(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    #expect(Connections.databaseNamed(inEnvOf: folder) == nil)
    let file = folder.appending(path: ".env")
    try "APP_NAME=Shop\n#DB_DATABASE=old\nDB_PORT = 3308\nDB_DATABASE=\"shop_live\"\n"
      .write(to: file, atomically: true, encoding: .utf8)
    let named = try #require(Connections.databaseNamed(inEnvOf: folder))
    #expect(named.name == "shop_live" && named.port == 3308)
    try "DB_CONNECTION=sqlite\nDB_DATABASE=/tmp/a.sqlite\n"
      .write(to: file, atomically: true, encoding: .utf8)
    #expect(Connections.databaseNamed(inEnvOf: folder) == nil)
  }

  @Test func thePortsASiteNames() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "p \(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    var site = Site(name: "shop", folder: folder)
    #expect(Connections.ports(namedBy: site).isEmpty)
    let file = folder.appending(path: ".env")
    try """
    APP_URL=https://shop.local
    DB_PORT=3308 # main
    #REDIS_PORT=6379
    # MEMCACHED_PORT=11211
    MAIL_PORT="1025"
    SEARCH=http://localhost:7700/
    """.write(to: file, atomically: true, encoding: .utf8)
    #expect(Connections.ports(namedBy: site) == [3308, 1025, 7700])
    site.environment = ["CACHE": "redis://127.0.0.1:6380/2", "PORT": "3000"]
    #expect(Connections.ports(namedBy: site) == [3308, 1025, 7700, 6380])
    site.environment = nil
    try "DB_CONNECTION=sqlite\nDB_PORT=3306\nREDIS_PORT=6379\n"
      .write(to: file, atomically: true, encoding: .utf8)
    #expect(Connections.ports(namedBy: site) == [6379])
    try
      "CACHE_STORE=database\nQUEUE_CONNECTION=sync\nREDIS_PORT=6379\nDB_SOCKET=/a b/mysql-3308.sock\n"
      .write(to: file, atomically: true, encoding: .utf8)
    #expect(Connections.ports(namedBy: site) == [3308])
    try "SESSION_DRIVER=redis\nCACHE_STORE=file\nREDIS_PORT=6379\nDSN=pgsql://[::1]:5433/x\n"
      .write(to: file, atomically: true, encoding: .utf8)
    #expect(Connections.ports(namedBy: site) == [6379, 5433])
    try """
    APP_URL=http://localhost:8000
    FRONTEND_URL=http://localhost:3000
    SANCTUM_STATEFUL_DOMAINS=localhost:5173
    DB_HOST=127.0.0.1
    DB_PORT=3308 # main
    REDIS_HOST=cache.example.com
    REDIS_PORT=6379
    MAIL_MAILER=log
    MAIL_HOST=127.0.0.1
    MAIL_PORT=2525
    MEILISEARCH_HOST=http://localhost:7700
    DATABASE_URL="postgresql://postgres:x@localhost:5433/shop"
    """.write(to: file, atomically: true, encoding: .utf8)
    #expect(
      Connections.portsHere(namedBy: site)
        == ["DB_PORT": 3308, "MEILISEARCH_HOST": 7700, "DATABASE_URL": 5433])
  }

  @Test func valuesAreWrittenIntoAnEnvFileAndACopyIsKept() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "w \(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let before =
      "# mine\nAPP_NAME=\"Shop\"\nDB_HOST = old\n# DB_PORT=3306\nDB_PASSWORD=secret\nMAIL_PORT=\"1025\""
    let lines = ["DB_HOST=127.0.0.1", "DB_PORT=3308", "DB_PASSWORD=", "MAIL_PORT=1025", "DB_NEW=1"]
    let merged = Connections.merge(lines, into: before)
    #expect(merged.changed == ["DB_HOST", "DB_PORT", "DB_PASSWORD"] && merged.added == ["DB_NEW"])
    #expect(
      merged.text
        == "# mine\nAPP_NAME=\"Shop\"\nDB_HOST=127.0.0.1\nDB_PORT=3308\nDB_PASSWORD=\nMAIL_PORT=\"1025\"\nDB_NEW=1\n"
    )
    #expect(Connections.merge(lines, into: before, adding: false).added.isEmpty)
    #expect(Connections.merge(lines, into: merged.text).text == merged.text)

    let file = folder.appending(path: ".env")
    try before.write(to: file, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    try Connections.write(lines, toEnvOf: folder, copyNamed: ".env.before-test")
    #expect(try String(contentsOf: file, encoding: .utf8) == merged.text)
    #expect(
      try String(contentsOf: folder.appending(path: ".env.before-test"), encoding: .utf8) == before)
    let permissions = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions]
    #expect(permissions as? Int == 0o600)
    try Connections.write(lines, toEnvOf: folder, copyNamed: ".env.before-test")
    #expect(
      try String(contentsOf: folder.appending(path: ".env.before-test"), encoding: .utf8) == before)

    let read = { (name: String) in
      try String(contentsOf: folder.appending(path: name), encoding: .utf8)
    }
    let second = try Connections.write(
      ["DB_NEW=2"], toEnvOf: folder, copyNamed: ".env.before-test")
    #expect(second?.lastPathComponent == ".env.before-test-2")
    #expect(try read(".env.before-test") == before && read(".env.before-test-2") == merged.text)
    try before.write(to: file, atomically: true, encoding: .utf8)
    let third = try Connections.write(lines, toEnvOf: folder, copyNamed: ".env.before-test")
    #expect(third?.lastPathComponent == ".env.before-test")
    #expect(
      try !FileManager.default.contentsOfDirectory(atPath: folder.path).contains {
        $0.hasSuffix("-3")
      })
  }

  @Test func theFileALinkPointsAtIsKeptAndNotTheLink() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "k \(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let shared = folder.appending(path: "shared.env")
    try "A=1\n".write(to: shared, atomically: true, encoding: .utf8)
    try FileManager.default.createSymbolicLink(
      at: folder.appending(path: ".env"), withDestinationURL: shared)
    let kept = try #require(
      try Connections.write(["A=2"], toEnvOf: folder, copyNamed: ".env.before-test"))
    #expect(try String(contentsOf: shared, encoding: .utf8) == "A=2\n")
    #expect(try String(contentsOf: kept, encoding: .utf8) == "A=1\n")
  }
}
