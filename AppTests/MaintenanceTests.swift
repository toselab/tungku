import AppKit
import Core
import SwiftUI
import Testing

@testable import App

@MainActor @Suite(.serialized) struct MaintenanceTests {
  @Test(.enabled(if: FrameworkTests.built.installed("httpd") != nil))
  func buildFilesCachesAndRemovedSitesAreListedAndCleared() async throws {
    try await FrameworkTests().withModel(holding: ["httpd"], http: 16890) { model, root in
      let files = FileManager.default
      let home = root.appending(path: "home")
      let project = root.appending(path: "sites/shop")
      model.agentHome = home
      var trashed: [URL] = []
      model.movesToTrash = { trashed.append($0) }
      let written = [
        (home, "go/pkg/mod/example.com/a/a.go", 300_000), (home, ".npm/_cacache/blob", 200_000),
        (project, "package.json", 2), (project, "node_modules/left/index.js", 90_000),
        (project, "Cargo.toml", 2), (project, "target/CACHEDIR.TAG", 2),
        (project, "target/debug/shop", 400_000), (project, "index.html", 20),
      ]
      for (folder, path, count) in written {
        let file = folder.appending(path: path)
        try files.createDirectory(
          at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: count).write(to: file)
      }
      try files.createDirectory(
        at: home.appending(path: ".hex/packages"), withIntermediateDirectories: true)
      chmod(home.appending(path: "go/pkg/mod/example.com/a").path, 0o555)

      #expect(await model.addSite(Site(name: "apptest-shop", folder: project)))
      await model.measure()
      #expect(model.buildFiles.map(\.item.title) == ["node_modules", "target"])
      #expect(model.buildFiles.allSatisfy { $0.site == "apptest-shop" && $0.item.bytes > 0 })
      #expect(model.caches.map(\.title) == ["Go's modules", "npm's cache"])
      #expect(model.caches.allSatisfy { $0.bytes > 0 } && model.removedSites.isEmpty)

      model.selection = .maintenance
      try await AppTests().snapshot(
        MainView(model: model), named: "main-maintenance-sites", width: 1000, height: 900)
      let site = try #require(model.sites.first)
      await model.start(site)
      let wasUp = !model.runningSites(in: project).isEmpty
      let target = try #require(model.buildFiles.last?.item)
      let asked = model.warning(clearing: target)
      #expect(model.owner(of: target) == "apptest-shop" && asked.contains("target (4"))
      #expect(asked.contains("not moved to the Trash") && asked.contains("Cargo builds it again"))
      #expect(asked.hasSuffix("apptest-shop is running and is stopped first."))
      await model.clear(target)
      #expect(model.maintenanceFailure == nil && !files.fileExists(atPath: target.folder.path))
      #expect(model.buildFiles.map(\.item.title) == ["node_modules"])
      #expect(wasUp && model.runningSites(in: project).isEmpty, "a running site is stopped first")
      let modules = try #require(model.caches.first)
      let shared = model.warning(clearing: modules)
      #expect(model.owner(of: modules) == nil && shared.contains("not moved to the Trash"))
      #expect(shared.contains("needs the internet") && shared.contains("while a build is running"))
      await model.clear(modules)
      #expect(model.maintenanceFailure == nil && !files.fileExists(atPath: modules.folder.path))
      #expect(files.fileExists(atPath: home.appending(path: "go/pkg").path))
      #expect(model.caches.map(\.title) == ["npm's cache"])

      await model.removeSite(site)
      #expect(model.sites.isEmpty && files.fileExists(atPath: project.path))
      await model.measure()
      let row = try #require(model.removedSites.first)
      #expect(model.removedSites.count == 1 && row.site.name == "apptest-shop")
      #expect(row.site.folder.standardizedFileURL.path == project.standardizedFileURL.path)
      #expect((row.bytes ?? 0) > 0 && row.built.map(\.title) == ["node_modules"])
      #expect(!row.hasDatabase && model.buildFiles.isEmpty)
      model.selection = .maintenance
      try await AppTests().snapshot(
        MainView(model: model), named: "main-maintenance", width: 1000, height: 1100)

      #expect(model.owner(of: row.built[0]) == "apptest-shop")
      let moved = model.warning(trashing: row)
      #expect(moved.contains("sites/shop (") && moved.hasSuffix("until you empty it."))
      await model.clear(row.built[0])
      #expect(model.removedSites.first?.built.isEmpty == true)
      #expect(!files.fileExists(atPath: project.appending(path: "node_modules").path))
      model.moveToTrash(row)
      #expect(trashed.map(\.path) == [row.site.folder.path] && model.maintenanceFailure == nil)
      #expect(model.removedSites.first?.bytes == nil)

      #expect(await model.addSite(Site(name: "apptest-shop", folder: project)))
      await model.measure()
      #expect(model.removedSites.isEmpty, "a folder that is served again is no leftover")
      await model.removeSite(try #require(model.sites.first))
      await model.measure()
      #expect(model.removedSites.count == 1, "one line per folder")
      model.forget(try #require(model.removedSites.first))
      await model.measure()
      #expect(model.removedSites.isEmpty && files.fileExists(atPath: project.path))

      model.record(removed: Site(name: "apptest-wide", folder: root))
      await model.measure()
      model.moveToTrash(try #require(model.removedSites.first))
      #expect(model.maintenanceFailure?.contains("still used") == true && trashed.count == 1)
    }
  }
}
