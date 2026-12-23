import Foundation
import Testing

@testable import Core

@Suite struct MaintenanceTests {
  let files = FileManager.default
  let root = FileManager.default.temporaryDirectory
    .appending(path: "c m \(UUID().uuidString.prefix(8))")

  func write(_ path: String, _ text: String = "x") throws {
    let place = root.appending(path: path)
    try files.createDirectory(
      at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(text.utf8).write(to: place)
  }

  @Test func aBuildFolderIsNamedOnlyBesideTheSignOfItsTool() throws {
    defer { try? files.removeItem(at: root) }
    for path in [
      "shop/Cargo.toml", "shop/target/CACHEDIR.TAG", "shop/target/debug/shop",
      "shop/package.json", "shop/node_modules/a/index.js", "shop/vendor/mine.php",
      "plain/target/notes.txt", "plain/node_modules/a.js", "plain/deps/a",
      "linked/package.json", "elsewhere/kept.js",
    ] { try write(path) }
    try files.createSymbolicLink(
      at: root.appending(path: "linked/node_modules"),
      withDestinationURL: root.appending(path: "elsewhere"))
    let shop = Maintenance.buildFolders(in: root.appending(path: "shop"))
    #expect(shop.map(\.title) == ["node_modules", "target"])
    #expect(Maintenance.buildFolders(in: root.appending(path: "plain")).isEmpty)
    #expect(Maintenance.buildFolders(in: root.appending(path: "linked")).isEmpty)
    #expect(Maintenance.measured(shop).allSatisfy { $0.bytes > 0 })
  }

  @Test func clearingTakesOnlyARealFolderInsideItsRoot() throws {
    defer {
      chmod(root.appending(path: "home/go/pkg/mod/a@v1").path, 0o755)
      try? files.removeItem(at: root)
    }
    for path in [
      "home/go/pkg/mod/a@v1/a.go", "home/.npm/_cacache/x", "home/.hex/hex.config", "out/kept",
    ] { try write(path) }
    let home = root.appending(path: "home")
    chmod(home.appending(path: "go/pkg/mod/a@v1/a.go").path, 0o444)
    chmod(home.appending(path: "go/pkg/mod/a@v1").path, 0o555)
    let caches = Maintenance.caches(in: home)
    #expect(caches.map(\.title) == ["Go's modules", "npm's cache"])
    for cache in caches { try Maintenance.clear(cache) }
    #expect(!files.fileExists(atPath: home.appending(path: "go/pkg/mod").path))
    #expect(files.fileExists(atPath: home.appending(path: "go/pkg").path))
    #expect(files.fileExists(atPath: home.appending(path: ".hex/hex.config").path))

    let out = root.appending(path: "out")
    let outside = Leftover(title: "out", folder: out, root: home, again: "")
    #expect(throws: SiteProblem.self) { try Maintenance.clear(outside) }
    let above = Leftover(title: "up", folder: home.appending(path: "../out"), root: home, again: "")
    #expect(throws: SiteProblem.self) { try Maintenance.clear(above) }
    #expect(throws: SiteProblem.self) {
      try Maintenance.clear(Leftover(title: "home", folder: home, root: home, again: ""))
    }
    try files.createSymbolicLink(at: home.appending(path: "link"), withDestinationURL: out)
    let linked = Leftover(
      title: "link", folder: home.appending(path: "link"), root: home, again: "")
    #expect(throws: SiteProblem.self) { try Maintenance.clear(linked) }
    try write("home/way/x")
    try files.removeItem(at: home.appending(path: "way"))
    try files.createSymbolicLink(at: home.appending(path: "way"), withDestinationURL: root)
    let through = Leftover(
      title: "out", folder: home.appending(path: "way/out"), root: home, again: "")
    #expect(throws: SiteProblem.self) { try Maintenance.clear(through) }
    #expect(files.fileExists(atPath: out.appending(path: "kept").path))
  }

  @Test func removedSitesAreKeptInAFile() throws {
    defer { try? files.removeItem(at: root) }
    try files.createDirectory(at: root, withIntermediateDirectories: true)
    let store = RemovedSites(file: root.appending(path: "removed.json"))
    #expect(store.all().isEmpty)
    let shop = RemovedSite(
      name: "shop", folder: root.appending(path: "shop"),
      removed: Date(timeIntervalSince1970: 1_800_000_000),
      database: SiteDatabase(server: "mysql-8.4", name: "shop"))
    try store.save([shop])
    #expect(store.all() == [shop])
  }
}
