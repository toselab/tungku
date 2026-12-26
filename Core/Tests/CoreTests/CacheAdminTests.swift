import Foundation
import Testing

@testable import Core

@Suite struct CacheAdminTests {
  @Test(
    .enabled(
      if: ["phpcacheadmin", "php", "valkey", "httpd"].allSatisfy {
        builtPrograms?.installed($0) != nil
      }))
  func showsOurCacheServersOverHTTPSUnderItsOwnName() async throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appending(path: "c a \(UUID().uuidString.prefix(8))")
    defer { try? files.removeItem(at: root) }
    try files.createDirectory(at: root, withIntermediateDirectories: true)
    let built = try #require(builtPrograms)
    try files.createSymbolicLink(
      at: root.appending(path: "programs"), withDestinationURL: built.programs)
    let locations = Locations(root: root)
    let (http, https, base, port) = (16722, 16723, 16980, 16721)
    let program = try #require(locations.installed("valkey"))
    let server = ServiceProcess(ServiceKind.valkey.command(program, port: port, in: locations))
    let tag = UUID().uuidString.prefix(6).lowercased()
    var site = Site(
      name: "ct-pca-\(tag)",
      folder: try #require(locations.installed("phpcacheadmin")).directory,
      extraNames: ["ct-more-\(tag).local", "ct-not-\(tag).local"], php: PHP.toolLine(in: locations))
    site.environment = ServiceKind.cacheAdminSettings(
      [(.valkey, "Valkey of the test", port), (.memcached, "Memcached of the test", 16724)],
      names: Array(site.names.prefix(2)), in: locations)
    #expect(site.environment?["PCA_REDIS_0_PORT"] == "\(port)")
    #expect(site.environment?["PCA_MEMCACHED_0_NAME"] == "Memcached of the test")
    let web = WebServer(
      program: try #require(locations.installed("httpd")), locations: locations, httpPort: http,
      httpsPort: https, authorityName: "Core Tests Local Authority", phpBasePort: base,
      tools: { [site] in [site] })
    do {
      try await server.start()
      try await web.start()
      await #expect(throws: SiteProblem.self) {
        try await web.save(Site(name: "phpcacheadmin", folder: root))
      }
      _ = try Tool.run(
        program.directory.appending(path: "bin/valkey-cli").path,
        ["-p", "\(port)", "SET", "lamp:seen", "yes"])
      let address = "https://\(site.address):\(https)"
      let curl = [
        "-sS", "-m", "30", "-k", "-L", "--resolve", "\(site.address):\(https):127.0.0.1",
      ]
      let page = try Tool.run("/usr/bin/curl", curl + ["\(address)/?dashboard=redis"])
      #expect(page.contains("standalone mode"))
      #expect(page.contains("lamp:seen"))
      for complaint in ["Deprecated", "Fatal error", "Warning", "No users are defined"] {
        #expect(!page.contains(complaint), "\(complaint)")
      }
      for (name, isAllowed) in zip(site.names, [true, true, false]) {
        let answer = try Tool.run(
          "/usr/bin/curl",
          [
            "-sS", "-m", "30", "-k", "-o", "/dev/null", "-w", "%{http_code}", "--resolve",
            "\(name):\(https):127.0.0.1", "https://\(name):\(https)/?dashboard=redis",
          ])
        #expect((answer == "200") == isAllowed, "\(name): \(answer)")
      }
      #expect(files.fileExists(atPath: locations.service("phpcacheadmin/tmp/twig").path))
      #expect(!files.fileExists(atPath: site.folder.appending(path: "tmp").path))
    } catch {
      Issue.record(error)
    }
    await web.stop()
    await server.stop()
    #expect(!somethingListens(on: https))
  }
}
