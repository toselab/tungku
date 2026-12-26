import Foundation
import Testing

@testable import Core

@Suite struct DatabaseTests {
  let root = FileManager.default.temporaryDirectory
    .appending(path: "c t \(UUID().uuidString.prefix(8))")

  @Test func refusesNamesThatAreNotPlainIdentifiers() {
    for name in ["shop", "shop_2", "_x", "A10"] { #expect(Database.isValidName(name)) }
    for name in ["", "2shop", "shop-2", "a b", "a`b", "a\"b", "a;b", "ünï"] {
      #expect(!Database.isValidName(name))
    }
    #expect(
      Database(kind: .valkey, program: .init(name: "v", version: "9", directory: root), port: 1)
        == nil)
  }

  @Test(arguments: ["postgresql", "mysql", "mariadb"])
  func createsLoadsSavesAndGrants(_ id: String) async throws {
    guard let kind = ServiceKind.all.first(where: { $0.id == id }), let builtPrograms,
      let index = ServiceKind.all.firstIndex(of: kind)
    else { return }
    let installed = kind.installed(in: builtPrograms)
    let wanted = id == "mysql" ? installed.filter { kind.line(of: $0) == "8.4" } : installed
    guard let program = wanted.first else { return }
    let port = 16413 + index
    let locations = Locations(root: root)
    let service = ServiceProcess(kind.command(program, port: port, in: locations))
    let database = try #require(Database(kind: kind, program: program, port: port))
    do {
      try await service.start()
      for _ in 0..<300 {
        if case .running = await service.state { break }
        try await Task.sleep(for: .milliseconds(100))
      }
      #expect(try database.names() == [])
      #expect(throws: DatabaseProblem.self) { try database.create("bad-name") }
      try database.create("shop")
      try database.addUser("shop_app", password: "it's \\ a \"secret\"", for: "shop")
      try database.addUser("shop_app", password: "p'w", for: "shop")

      let plain = root.appending(path: "first dump.sql")
      try "CREATE TABLE items (name varchar(40)); INSERT INTO items VALUES ('lamp');\n"
        .write(to: plain, atomically: true, encoding: .utf8)
      try database.load(plain, into: "shop")
      let saved = root.appending(path: "saved dump.sql.gz")
      try database.save("shop", to: saved)
      let size = try saved.resourceValues(forKeys: [.fileSizeKey]).fileSize
      #expect(throws: ToolFailure.self) { try database.save("no_such_database", to: saved) }
      #expect(try saved.resourceValues(forKeys: [.fileSizeKey]).fileSize == size)
      #expect(!FileManager.default.fileExists(atPath: saved.path + ".partial"))
      try database.create("shop_copy")
      try database.load(saved, into: "shop_copy")
      #expect(try database.names() == ["shop", "shop_copy"])

      let asUser =
        id == "postgresql"
        ? [
          "-X", "-h", "127.0.0.1", "-p", "\(port)", "-U", "shop_app", "-d", "shop", "-Atc",
          "SELECT name FROM items",
        ]
        : [
          "--no-defaults", "--protocol=TCP", "-h", "127.0.0.1", "-P", "\(port)", "-u",
          "shop_app", "-pp'w", "-N", "-e", "SELECT name FROM shop.items",
        ]
      let client = program.directory.appending(path: "bin/\(id == "postgresql" ? "psql" : id)")
      #expect(try Tool.run(client.path, asUser).contains("lamp"))
      if id == "mysql" {
        let trigger =
          "CREATE TRIGGER shop.named BEFORE INSERT ON shop.items FOR EACH ROW SET @n = 1"
        _ = try Tool.run(client.path, Array(asUser.dropLast()) + [trigger])
      }

      let folder = Backups.folder(server: kind.instance(program), database: "shop", in: locations)
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      let backup = Backups.newFile(in: folder)
      try database.save("shop", to: backup)
      #expect(Backups.list(in: folder).map(\.file) == [backup])
      #expect(Backups.list(in: folder).first.map { $0.size > 0 } == true)
      let server = kind.instance(program)
      #expect(Backups.newest(server: server, in: locations) == Backups.list(in: folder)[0].date)
      #expect(Backups.newest(server: "none-1", in: locations) == nil)
      let all = Backups.all(in: locations)
      #expect(all.map(\.server) == [server] && all.map(\.database) == ["shop"])
      #expect(all.map(\.backup) == Backups.list(in: folder))
      #expect(Backups.newFile(in: folder).lastPathComponent != backup.lastPathComponent)
      let stamp = Date(timeIntervalSince1970: 0)
      #expect(
        Backups.newFile(in: folder, at: stamp).path != Backups.newFile(in: folder, at: stamp).path)
      #expect(Backups.newFile(in: folder, label: "before-restore").path.hasSuffix(".sql.gz"))
      let more = root.appending(path: "more.sql")
      try "CREATE TABLE extra (id int); INSERT INTO items VALUES ('desk');\n"
        .write(to: more, atomically: true, encoding: .utf8)
      try database.load(more, into: "shop")
      #expect(try Tool.run(client.path, asUser).contains("desk"))
      try database.restore(backup, into: "shop")
      let restored = try Tool.run(client.path, asUser)
      #expect(restored.contains("lamp") && !restored.contains("desk"))
      try database.load(more, into: "shop")

      let broken = root.appending(path: "broken.sql")
      try "THIS IS NOT SQL;\n".write(to: broken, atomically: true, encoding: .utf8)
      #expect(throws: ToolFailure.self) { try database.load(broken, into: "shop") }
    } catch {
      Issue.record(error)
    }
    await service.stop(killAfter: .seconds(30))
    #expect(await service.state == .stopped)
    try? FileManager.default.removeItem(at: root)
  }

  @Test(.enabled(if: builtPrograms?.installed("mongodb") != nil))
  func mongoDBIsListedSavedAndRestored() async throws {
    let kind = ServiceKind.mongodb
    let program = try #require(builtPrograms?.installed("mongodb"))
    let port = 16426
    let locations = Locations(root: root)
    let service = ServiceProcess(kind.command(program, port: port, in: locations))
    let database = try #require(Database(kind: kind, program: program, port: port))
    #expect(!database.isSQL && database.accepts("shop-2") && !database.accepts("a.b"))
    for name in ["shop+1", "größe", "a@b", "x(1)"] { #expect(database.accepts(name), "\(name)") }
    for name in ["", "a b", "a/b", "a\\b", "a\"b", "a$b", "a*", "-a", "a\nb", "a'b"] {
      #expect(!database.accepts(name), "\(name)")
    }
    #expect(!database.accepts(String(repeating: "ä", count: 32)))
    let ask = { (script: String) in
      try Tool.run(
        program.directory.appending(path: "bin/mongosh").path,
        ["--quiet", "--norc", "mongodb://127.0.0.1:\(port)", "--eval", script],
        environment: ["HOME": root.path])
    }
    do {
      try await service.start()
      for _ in 0..<300 where (try? database.names()) == nil {
        try await Task.sleep(for: .milliseconds(100))
      }
      #expect(try database.names() == [])
      #expect(throws: DatabaseProblem.self) { try database.create("shop") }
      _ = try ask("db.getSiblingDB('shop-2').items.insertOne({name: 'lamp'})")
      #expect(try database.names() == ["shop-2"])
      let folder = Backups.folder(
        server: kind.instance(program), database: "shop-2", in: locations)
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      let backup = Backups.newFile(in: folder, suffix: database.backupSuffix)
      try database.save("shop-2", to: backup)
      #expect(backup.lastPathComponent.hasSuffix(".archive.gz"))
      #expect(Backups.list(in: folder).map(\.file) == [backup])
      #expect(Backups.list(in: folder).first.map { $0.size > 0 } == true)
      #expect(!FileManager.default.fileExists(atPath: backup.path + ".partial"))
      #expect(throws: DatabaseProblem.self) { try database.save("a.b", to: backup) }
      _ = try ask(
        "db.getSiblingDB('shop-2').items.insertOne({name: 'desk'}); "
          + "db.getSiblingDB('shop-2').extra.insertOne({id: 1})")
      try database.restore(backup, into: "shop-2")
      let restored = try ask(
        "print(db.getSiblingDB('shop-2').items.find().toArray().map(found => found.name).join()"
          + " + ' ' + db.getSiblingDB('shop-2').getCollectionNames().join())")
      #expect(restored.trimmingCharacters(in: .whitespacesAndNewlines) == "lamp items")
      _ = try ask("db.getSiblingDB('shop+1').items.insertOne({name: 'pen'})")
      let odd = Backups.folder(server: kind.instance(program), database: "shop+1", in: locations)
      try FileManager.default.createDirectory(at: odd, withIntermediateDirectories: true)
      let saved = Backups.newFile(in: odd, suffix: database.backupSuffix)
      try database.save("shop+1", to: saved)
      _ = try ask("db.getSiblingDB('shop+1').items.deleteMany({})")
      try database.restore(saved, into: "shop+1")
      let kept = try ask("print(db.getSiblingDB('shop+1').items.countDocuments())")
      #expect(kept.trimmingCharacters(in: .whitespacesAndNewlines) == "1")
    } catch {
      Issue.record(error)
    }
    await service.stop(killAfter: .seconds(30))
    #expect(await service.state == .stopped)
    try? FileManager.default.removeItem(at: root)
  }
}
