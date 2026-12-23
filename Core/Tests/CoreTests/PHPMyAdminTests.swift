import Foundation
import Testing

@testable import Core

@Suite struct PHPMyAdminTests {
  @Test(
    .enabled(
      if: ["phpmyadmin", "php", "mysql", "httpd"].allSatisfy {
        builtPrograms?.installed($0) != nil
      }))
  func opensADatabaseSignedInOverHTTPSUnderItsOwnName() async throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appending(path: "c p \(UUID().uuidString.prefix(8))")
    defer { try? files.removeItem(at: root) }
    try files.createDirectory(at: root, withIntermediateDirectories: true)
    let built = try #require(builtPrograms)
    try files.createSymbolicLink(
      at: root.appending(path: "programs"), withDestinationURL: built.programs)
    let locations = Locations(root: root)
    let (http, https, base, port) = (16455, 16456, 16970, 16457)
    let kind = ServiceKind.mysql
    let program = try #require(kind.installed(in: locations).first { kind.line(of: $0) == "8.4" })
    let server = ServiceProcess(kind.command(program, port: port, in: locations))
    let site = Site(
      name: "ct-pma-\(UUID().uuidString.prefix(6).lowercased())",
      folder: try #require(locations.installed("phpmyadmin")).directory,
      php: PHP.lines(in: locations).keys.max {
        $0.compare($1, options: .numeric) == .orderedAscending
      })
    let web = WebServer(
      program: try #require(locations.installed("httpd")), locations: locations, httpPort: http,
      httpsPort: https, authorityName: "Core Tests Local Authority", phpBasePort: base,
      tools: { [site] })
    do {
      try await server.start()
      try ServiceKind.writePHPMyAdminConfig(
        [(title: "Not there", port: 16458), (title: "It's MySQL 8.4", port: port)], in: locations)
      try await web.start()
      await #expect(throws: SiteProblem.self) {
        try await web.save(Site(name: "phpmyadmin", folder: root))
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
      let link = try #require(
        ServiceKind.phpMyAdminURL(at: address, server: 2, database: "shop"))
      #expect(
        link.absoluteString == "\(address)/index.php?route=/database/structure&server=2&db=shop")
      let curl = [
        "-sS", "-m", "30", "-k", "-L", "--resolve", "\(site.address):\(https):127.0.0.1",
      ]
      let tables = try Tool.run("/usr/bin/curl", curl + [link.absoluteString])
      #expect(tables.contains("lamp_orders") && !tables.contains("pma_username"))
      let home = try Tool.run(
        "/usr/bin/curl",
        curl + [try #require(ServiceKind.phpMyAdminURL(at: address, server: 2)).absoluteString])
      #expect(home.contains("It&#039;s MySQL 8.4") || home.contains("It's MySQL 8.4"))
      for complaint in ["Deprecated", "Fatal error", "blowfish_secret", "configuration storage"] {
        #expect(!home.contains(complaint), "\(complaint)")
      }
      #expect(files.fileExists(atPath: locations.service("phpmyadmin/tmp/twig").path))
      #expect(
        try Tool.run(
          "/usr/bin/curl", curl + ["-o", "/dev/null", "-w", "%{http_code}", "\(address)/setup/"])
          == "404")
    } catch {
      Issue.record(error)
    }
    await web.stop()
    await server.stop()
    #expect(!somethingListens(on: https))
  }
}
