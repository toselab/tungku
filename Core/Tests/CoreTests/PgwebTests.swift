import Foundation
import Testing

@testable import Core

@Suite struct PgwebTests {
  @Test(
    .enabled(
      if: ["pgweb", "httpd", "postgresql"].allSatisfy { builtPrograms?.installed($0) != nil }))
  func aSessionOpensOneDatabaseOverHTTPSUnderItsOwnName() async throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appending(path: "c p \(UUID().uuidString.prefix(8))")
    defer { try? files.removeItem(at: root) }
    try files.createDirectory(at: root, withIntermediateDirectories: true)
    let built = try #require(builtPrograms)
    try files.createSymbolicLink(
      at: root.appending(path: "programs"), withDestinationURL: built.programs)
    let locations = Locations(root: root)
    let (http, https, page, port) = (16451, 16452, 16453, 16454)
    let postgres = try #require(ServiceKind.postgresql.installed(in: locations).first)
    let server = ServiceProcess(ServiceKind.postgresql.command(postgres, port: port, in: locations))
    let database = try #require(Database(kind: .postgresql, program: postgres, port: port))
    let program = try #require(locations.installed("pgweb"))
    let pgweb = ServiceProcess(ServiceKind.pgweb.command(program, port: page, in: locations))
    let site = Site(
      name: "ct-pg-\(UUID().uuidString.prefix(6).lowercased())", folder: program.directory,
      proxy: page)
    let web = WebServer(
      program: try #require(locations.installed("httpd")), locations: locations, httpPort: http,
      httpsPort: https, authorityName: "Core Tests Local Authority", tools: { [site] })
    do {
      try await server.start()
      for _ in 0..<300 {
        if case .running = await server.state { break }
        try await Task.sleep(for: .milliseconds(100))
      }
      try database.create("shop")
      let dump = root.appending(path: "dump.sql")
      try "CREATE TABLE lamp_orders (name varchar(40));\n"
        .write(to: dump, atomically: true, encoding: .utf8)
      try database.load(dump, into: "shop")
      try await pgweb.start()
      try await web.start()
      for _ in 0..<100 where !(somethingListens(on: page) && somethingListens(on: https)) {
        try await Task.sleep(for: .milliseconds(100))
      }
      let address = "https://\(site.address):\(https)"
      let secure = ["-sS", "-m", "10", "-k", "--resolve", "\(site.address):\(https):127.0.0.1"]
      let session = ["-H", "x-session-id: one"]
      let connected = try Tool.run(
        "/usr/bin/curl",
        secure + session + [
          "--data-urlencode", "url=\(ServiceKind.pgwebConnection(port: port, database: "shop"))",
          "\(address)/api/connect",
        ])
      #expect(connected.contains("\"current_database\":\"shop\""))
      let objects = try Tool.run("/usr/bin/curl", secure + session + ["\(address)/api/objects"])
      #expect(objects.contains("lamp_orders"))
      let other = try Tool.run(
        "/usr/bin/curl", secure + ["-H", "x-session-id: two", "\(address)/api/objects"])
      #expect(!other.contains("lamp_orders"))
      let opened = try Tool.run(
        "/usr/bin/curl",
        secure + ["-o", "/dev/null", "-w", "%{http_code}", "\(address)/?session=one"])
      #expect(opened == "200")
      if let network = try? Tool.run("/usr/sbin/ipconfig", ["getifaddr", "en0"])
        .trimmingCharacters(in: .whitespacesAndNewlines), !network.isEmpty
      {
        let refused = try Tool.run(
          "/usr/bin/curl",
          secure + ["--interface", network, "-o", "/dev/null", "-w", "%{http_code}", address])
        #expect(refused == "403")
        #expect(
          (try? Tool.run("/usr/bin/curl", ["-sS", "-m", "3", "http://\(network):\(page)/"])) == nil)
      }
      let folder = root.appending(path: "Sites/mine")
      try files.createDirectory(at: folder, withIntermediateDirectories: true)
      await #expect(throws: SiteProblem.self) {
        try await web.save(Site(name: "pgweb", folder: folder))
      }
    } catch {
      Issue.record(error)
    }
    await web.stop()
    await pgweb.stop()
    await server.stop(killAfter: .seconds(30))
    #expect(!somethingListens(on: page) && !somethingListens(on: port))
  }
}
