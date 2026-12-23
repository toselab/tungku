import Foundation
import Testing

@testable import Core

@Suite struct AdminerTests {
  @Test(
    .enabled(
      if: ["adminer", "php", "mysql", "httpd"].allSatisfy { builtPrograms?.installed($0) != nil }))
  func opensADatabaseSignedInOverHTTPSUnderItsOwnName() async throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appending(path: "c a \(UUID().uuidString.prefix(8))")
    defer { try? files.removeItem(at: root) }
    try files.createDirectory(at: root, withIntermediateDirectories: true)
    let built = try #require(builtPrograms)
    try files.createSymbolicLink(
      at: root.appending(path: "programs"), withDestinationURL: built.programs)
    let locations = Locations(root: root)
    let (http, https, base, port) = (16431, 16432, 16950, 16433)
    let kind = ServiceKind.mysql
    let program = try #require(kind.installed(in: locations).first { kind.line(of: $0) == "8.4" })
    let server = ServiceProcess(kind.command(program, port: port, in: locations))
    let tag = UUID().uuidString.prefix(6).lowercased()
    let site = Site(
      name: "ct-adminer-\(tag)", folder: ServiceKind.adminerPages(in: locations),
      extraNames: ["ct-db-\(tag).local"], php: PHP.toolLine(in: locations))
    let adminer = try #require(locations.installed("adminer"))
    let web = WebServer(
      program: try #require(locations.installed("httpd")), locations: locations, httpPort: http,
      httpsPort: https, authorityName: "Core Tests Local Authority", phpBasePort: base,
      tools: { [site] })
    do {
      try ServiceKind.writeAdminerServers([], adminer: adminer, in: locations)
      try await server.start()
      try await web.start()
      #expect(web.store.all().isEmpty)
      let folder = root.appending(path: "Sites/mine")
      try files.createDirectory(at: folder, withIntermediateDirectories: true)
      for mine in [
        Site(name: "adminer", folder: folder), Site(name: site.name, folder: folder),
        Site(name: "ct-mine-\(tag)", folder: folder, extraNames: ["adminer.local"]),
        Site(name: "ct-mine-\(tag)", folder: folder, extraNames: site.extraNames),
      ] {
        await #expect(throws: SiteProblem.self) { try await web.save(mine) }
      }
      for _ in 0..<300 {
        if case .running = await server.state { break }
        try await Task.sleep(for: .milliseconds(100))
      }
      let database = try #require(Database(kind: kind, program: program, port: port))
      try database.create("shop")
      let dump = root.appending(path: "dump.sql")
      try "CREATE TABLE lamp_orders (id int);\n".write(to: dump, atomically: true, encoding: .utf8)
      try database.load(dump, into: "shop")

      let address = "https://\(site.address):\(https)"
      let link = try #require(kind.adminerURL(at: address, program: program, database: "shop"))
      #expect(link.absoluteString == "\(address)/mysql-8.4?db=shop")
      let jar = root.appending(path: "cookies").path
      let resolve = ["--resolve", "\(site.address):\(https):127.0.0.1"]
      let status = ["-sS", "-k", "-o", "/dev/null", "-w", "%{http_code}"] + resolve
      let followed =
        ["-sS", "-m", "20", "-k", "-L", "-c", jar, "-b", jar, "-w", "%{url_effective}"] + resolve
      #expect(try Tool.run("/usr/bin/curl", status + [link.absoluteString]) == "404")
      let stopped = InstalledProgram(name: "mysql", version: "5.7.1", directory: root)
      try ServiceKind.writeAdminerServers(
        [(kind, stopped, 16434), (kind, program, port)], adminer: adminer, in: locations)
      #expect(try Tool.run("/usr/bin/curl", status + ["\(address)/mysql-5.7"]) == "503")
      #expect(try Tool.run("/usr/bin/curl", status + ["\(address)/oracle"]) == "404")
      let page = try Tool.run("/usr/bin/curl", followed + [link.absoluteString])
      #expect(page.contains("mysql-8.4?db=shop&amp;select=lamp_orders"))
      #expect(page.hasSuffix("/mysql-8.4?db=shop"))
      #expect(!page.contains("username=") && !page.contains("server=127"))
      #expect(!page.contains("auth[username]"))
      let byKind = try Tool.run("/usr/bin/curl", followed + ["\(address)/mysql"])
      #expect(byKind.contains(">shop<") && byKind.contains("mysql?db=shop"))
      #expect(byKind.hasSuffix("/mysql") && !byKind.contains("username=root"))
      for old in ["?server=127.0.0.1:\(port)&username=root&db=shop", "?open=server&port=\(port)"] {
        let moved = try Tool.run("/usr/bin/curl", followed + ["\(address)/\(old)"])
        #expect(moved.contains("/mysql-8.4") && !moved.contains("auth[username]"), "\(old)")
      }
      let form = try Tool.run("/usr/bin/curl", followed + ["\(address)/mysql-8.4?sql="])
      let token = try #require(form.firstMatch(of: /name='token' value='([^']+)'/)?.1)
      let answer = try Tool.run(
        "/usr/bin/curl",
        followed + [
          "--data-urlencode", "query=SELECT 6 * 7 AS product", "--data-urlencode",
          "token=\(token)", "\(address)/mysql-8.4?sql=",
        ])
      #expect(answer.contains(">42<"))
      #expect(
        try Tool.run(
          "/usr/bin/curl",
          [
            "-sS", "-k", "-o", "/dev/null", "-w", "%{http_code}", "--resolve",
            "elsewhere.example:\(https):127.0.0.1", "https://elsewhere.example:\(https)/",
          ]) == "404")
      try files.removeItem(at: locations.service("adminer").appending(path: "servers.json"))
      #expect(try Tool.run("/usr/bin/curl", status + ["\(address)/"]) == "503")
      let postgres = InstalledProgram(name: "postgresql", version: "19.1", directory: root)
      try ServiceKind.writeAdminerServers(
        [(.postgresql, postgres, 16434), (.valkey, stopped, port), (kind, program, port)],
        adminer: adminer, in: locations)
      #expect(try Tool.run("/usr/bin/curl", status + ["\(address)/pgsql"]) == "503")
      let bare = try Tool.run("/usr/bin/curl", followed + ["\(address)/"])
      #expect(bare.contains(">shop<") && bare.hasSuffix("/mysql-8.4"))
      try ServiceKind.writeAdminerServers([], adminer: adminer, in: locations)
      let none = try Tool.run("/usr/bin/curl", ["-sS", "-k"] + resolve + ["\(address)/"])
      #expect(none.hasPrefix("No database server is running."))
      #expect(ServiceKind.valkey.adminerURL(at: address, program: stopped) == nil)
      #expect(
        ServiceKind.postgresql.adminerURL(at: "https://adminer.local", program: postgres)?
          .absoluteString == "https://adminer.local/postgresql-19")
    } catch {
      Issue.record(error)
    }
    await web.stop()
    await server.stop()
    #expect(!somethingListens(on: https))
  }
}
