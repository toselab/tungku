import AppKit
import Core
import CryptoKit
import SwiftUI
import Testing

@testable import App

@MainActor final class Counter {
  var count = 0
}

@MainActor @Suite(.serialized) struct AppTests {
  nonisolated static let repo = URL(filePath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent()
  nonisolated static let dataRoot = repo.appending(path: ".work/run-tests")
  nonisolated static let catalogFolder = repo.appending(path: ".work/run-tests/catalog")
    .resolvingSymlinksInPath()
  let port = 16382
  let log = FileManager.default.temporaryDirectory
    .appending(path: "app-tests-\(UUID().uuidString).log")

  func service(_ executable: String, _ arguments: String...) -> ServiceModel {
    ServiceModel(
      kind: .valkey,
      program: InstalledProgram(name: "valkey", version: "9.2.2", directory: Self.dataRoot),
      port: port,
      command: ServiceCommand(
        executable: URL(filePath: executable), arguments: arguments, log: log))
  }

  func wait(for status: String, of service: ServiceModel) async {
    for _ in 0..<100 where service.status != status {
      try? await Task.sleep(for: .milliseconds(50))
    }
  }

  @Test func theTestRunShowsNoWindowAndNoDockIcon() async throws {
    try await Task.sleep(for: .seconds(1))
    #expect(NSApp.activationPolicy() == .accessory)
    #expect(NSApp.windows.filter { $0.isVisible && $0.frame.height > 0 }.map(\.title) == [])
  }

  @Test func theMenuBarDrawingsAreTemplatesAndTheIdleOnesAreFainter() throws {
    let strongest = { (name: String) throws -> [Double] in
      let image = try #require(NSImage(named: name))
      #expect(image.isTemplate && image.size == NSSize(width: 17, height: 18))
      let picture = try #require(
        NSBitmapImageRep(
          bitmapDataPlanes: nil, pixelsWide: 34, pixelsHigh: 36, bitsPerSample: 8,
          samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
          bytesPerRow: 0, bitsPerPixel: 0))
      NSGraphicsContext.saveGraphicsState()
      NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: picture)
      image.draw(in: NSRect(x: 0, y: 0, width: 34, height: 36))
      NSGraphicsContext.restoreGraphicsState()
      let alpha = { (x: Int, y: Int) in Double(picture.colorAt(x: x, y: y)?.alphaComponent ?? 0) }
      return [alpha(17, 4), alpha(27, 28)].map { ($0 * 10).rounded() / 10 }
    }
    #expect(try strongest("menu-bar") == [1, 0])
    #expect(try strongest("menu-bar-idle") == [0.5, 0])
    #expect(try strongest("menu-bar-attention") == [1, 1])
    #expect(try strongest("menu-bar-idle-attention") == [0.5, 1])
  }

  @Test func startAndStopChangeWhatIsShown() async {
    defer { try? FileManager.default.removeItem(at: log) }
    let service = service("/bin/sleep", "30")
    #expect(service.status == "Stopped")
    #expect(service.stateSymbol == "circle")
    await service.toggle()
    await wait(for: "Running on port 16382", of: service)
    #expect(service.status == "Running on port 16382")
    #expect(service.stateSymbol == "circle.fill")
    await service.toggle()
    #expect(service.status == "Stopped")
    #expect(!service.needsAttention)
  }

  @Test func aProgramThatCannotStartNeedsAttention() async {
    let service = service("/nonexistent/program")
    await service.toggle()
    #expect(service.status.hasPrefix("Stopped: "))
    #expect(service.stateSymbol == "diamond.fill")
  }

  @Test func aProgramThatStopsByItselfNeedsAttention() async {
    defer { try? FileManager.default.removeItem(at: log) }
    var reported: [String] = []
    ServiceModel.stayedStopped = { reported.append($0.id) }
    defer { ServiceModel.stayedStopped = nil }
    let service = service("/bin/sh", "-c", "exit 3")
    await service.toggle()
    await wait(for: "Stopped unexpectedly", of: service)
    #expect(service.status == "Stopped unexpectedly")
    #expect(service.stateSymbol == "diamond.fill")
    #expect(reported.isEmpty)
    let slow = self.service("/bin/sh", "-c", "sleep 5.3; exit 3")
    await slow.toggle()
    try? await Task.sleep(for: .seconds(5))
    #expect(reported == [service.id])
    #expect(!service.ranAWhile)
    await wait(for: "Stopped unexpectedly", of: slow)
    #expect(slow.ranAWhile)
  }

  @Test func theNoticesSayWhatHappenedAndSeveralAreOne() async throws {
    let file = FileManager.default.temporaryDirectory
      .appending(path: "notice \(UUID().uuidString).log")
    defer { try? FileManager.default.removeItem(at: file) }
    let own = "2026-12-20T07:00:00Z [notice] Stopped unexpectedly (status 1). Starting it again."
    try Data("starting\nPHP Fatal error: boom\n\(own)\n\n".utf8).write(to: file)
    let ran = Notice.ended(
      "Worker of shop", id: "command shop-worker", ran: true, log: file, site: "shop")
    #expect(ran.title == "Worker of shop stopped unexpectedly")
    #expect(
      ran.body == "\(appName) did not start it again. Last in its log: PHP Fatal error: boom")
    #expect(ran.canStartAgain && ran.log == file.path)
    let never = Notice.ended(
      "MySQL 8.4", id: "mysql-8.4", ran: false, log: file.appendingPathExtension("none"),
      service: "mysql-8.4")
    #expect(never.title == "MySQL 8.4 did not start" && never.body == "Its log is empty.")
    let clean = own.replacing("Stopped unexpectedly (status 1)", with: "Ended by itself (status 0)")
    try Data("done\n\(clean)\n".utf8).write(to: file)
    let done = Notice.ended(
      "Worker of shop", id: "command shop-worker", ran: false, cleanly: true, log: file)
    #expect(done.title == "Worker of shop ended by itself")
    #expect(done.body == "\(appName) did not start it again. Last in its log: done")
    let other = Notice(id: "link shop", what: "shop", title: "ended", body: "")
    #expect(Notices.gathered([ran, other]) == [ran, other])
    let both = Notices.gathered([ran, other, never])
    #expect(both.map(\.title) == ["2 stopped unexpectedly", "ended"])
    #expect(both.first?.body == "Worker of shop and MySQL 8.4. Home lists them.")
    for (state, words) in [
      (NoticePermission.allowed, "Allowed"), (.off, "Not allowed"), (.notAsked, "Not asked yet"),
    ] {
      let check = Notices.check(state)
      #expect(check.title == "Notifications" && check.state == words && check.isOptional)
      #expect(check.passed == (state == .allowed))
    }
    var told: [Notice] = []
    let real = Notices.deliver
    Notices.deliver = { told.append($0) }
    defer { Notices.deliver = real }
    Notices.tell(ran)
    Notices.tell(never)
    try await Task.sleep(for: .seconds(2))
    #expect(told.map(\.id) == ["several"])
    Notices.tell(other)
    try await Task.sleep(for: .seconds(2))
    #expect(told.map(\.id) == ["several", "link shop"])
  }

  @Test func aStartByHandIsNotCalledStartedAgain() async {
    let once = log.path + "-once"
    defer { for file in [log.path, once] { try? FileManager.default.removeItem(atPath: file) } }
    let service = service(
      "/bin/sh", "-c", "[ -e '\(once)' ] && exec sleep 30; touch '\(once)'; exit 3")
    await service.toggle()
    await wait(for: "Stopped unexpectedly", of: service)
    await service.toggle()
    await wait(for: "Running on port \(port)", of: service)
    try? await Task.sleep(for: .milliseconds(300))
    #expect(service.pageStatus == "Running on port \(port)")
    await service.toggle()
  }

  @Test(.enabled(if: Locations(root: dataRoot).installed("valkey") != nil))
  func theWindowListsAndRunsAnInstalledService() async throws {
    let name = "app-tests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    defaults.set("\(port)", forKey: "valkeyPort")
    let model = AppModel(defaults: defaults, dataRoot: Self.dataRoot)
    let valkey = try #require(model.services.first { $0.kind == .valkey })
    #expect(valkey.title == "Valkey 9")
    model.selection = .service(valkey.id)
    #expect(model.selectedService === valkey)
    try await snapshot(MainView(model: model), named: "main-stopped")
    await valkey.toggle()
    await wait(for: "Running on port 16382", of: valkey)
    #expect(valkey.status == "Running on port 16382")
    #expect(model.running.count == 1)
    try await snapshot(MainView(model: model), named: "main-running")
    model.selection = .home
    try await snapshot(MainView(model: model), named: "main-home", settle: .seconds(1))
    try await snapshot(
      MainView(model: model).environment(\.sidebarRowSize, .large), named: "main-home-large",
      settle: .seconds(1))
    try await snapshot(
      MainView(model: model), named: "main-home-dark", width: 1100, height: 760,
      settle: .seconds(1), appearance: .darkAqua)
    model.selection = .service(valkey.id)
    #expect(model.logSources.contains { $0.title == "valkey-9.log" })
    let tail = LogsView.tail(of: valkey.log, count: 3)
    #expect(tail.lines.count == 3 && tail.size > 0 && tail.changed != nil)
    #expect(tail.lines.last?.text.contains("Ready to accept connections") == true)
    #expect(tail.lines.last?.level == .info)
    model.selection = .logs
    try await snapshot(MainView(model: model), named: "main-logs", settle: .seconds(1))
    let sample = model.logFolder.appending(path: "a-sample.log")
    try """
    [15-Dec-2026 17:00:00] NOTICE: fpm is running, pid 4
    [15-Dec-2026 17:00:01] WARNING: [pool www] child 7 said into stderr
    PHP Fatal error:  Uncaught Exception in /site/index.php:3
    127.0.0.1 - - [15/Dec/2026:17:00:02 +0600] "GET /gone HTTP/1.1" 404 196
    """.write(to: sample, atomically: true, encoding: .utf8)
    #expect(LogsView.tail(of: sample).lines.map(\.level) == [.info, .warning, .error, .warning])
    let sampled = [LogSource(title: "sample", file: sample)]
    #expect(
      LogsView.merged(sampled, least: .error).lines.map(\.text)
        == ["sample  PHP Fatal error:  Uncaught Exception in /site/index.php:3"])
    #expect(LogsView.merged(sampled, least: .error, since: .now).lines.isEmpty)
    #expect(LogsView.lastWritten(of: model.logSources)?.title == "a-sample.log")
    try await snapshot(MainView(model: model), named: "main-logs-levels", settle: .seconds(1))
    let empty = model.logFolder.appending(path: "a-empty.log")
    try Data().write(to: empty)
    #expect(LogsView.lastWritten(of: model.logSources)?.title == "a-sample.log")
    model.selection = .home
    model.show(log: empty)
    #expect(model.selection == .logs && model.wantedLog == empty)
    try await snapshot(MainView(model: model), named: "main-logs-empty", settle: .seconds(1))
    #expect(model.wantedLog == nil)
    try FileManager.default.removeItem(at: sample)
    try FileManager.default.removeItem(at: empty)
    model.selection = .service(valkey.id)
    await model.stopAll()
    await wait(for: "Stopped", of: valkey)
    #expect(valkey.status == "Stopped")
    #expect(model.running.isEmpty)

    let folder = Self.dataRoot.path
    func ask(_ words: String..., isAgent: Bool = false) async -> ControlReply {
      await model.answer(ControlRequest(arguments: words, folder: folder, isAgent: isAgent))
    }
    let started = await ask("start", "valkey")
    #expect(started.status == 0 && started.text == "Valkey 9: Running on port 16382")
    #expect(await ask("status").text.contains("service\tvalkey-9\tValkey 9\t127.0.0.1:16382"))
    let followed = await ask("logs", "valkey-9", "-f")
    #expect(followed.run?.suffix(5) == ["/usr/bin/tail", "-n", "50", "-f", valkey.log.path])
    #expect(await ask("stop", "nothing").status == 1)
    #expect(await ask("status", isAgent: true).status == 77)
    defaults.set(true, forKey: "agentsAllowed")
    #expect(await ask("status", isAgent: true).status == 0)
    #expect(await ask("stop", "all", isAgent: true).text.contains("Valkey 9: Stopped"))
    #expect(await ask("site", "remove", "any", isAgent: true).status == 77)
    #expect(await ask("install", "php", isAgent: true).status == 77)
    #expect(await ask("remove", "valkey", isAgent: true).status == 77)
    defaults.set(false, forKey: "agentsMayRun")
    #expect(await ask("start", "valkey", isAgent: true).status == 77)
    #expect(model.running.isEmpty)
    let socket = Control.socket(in: Locations(root: Self.dataRoot))
    let overSocket = await Task.detached {
      Control.send(ControlRequest(arguments: ["status"], folder: folder), to: socket)
    }.value
    #expect(overSocket?.text.contains("valkey-9") == true)
    AppModel.settings.set(true, forKey: "agentsAllowed")
    defer { AppModel.settings.removeObject(forKey: "agentsAllowed") }
    try await snapshot(
      TerminalSettings(model: model), named: "settings-agents", width: 620, height: 1000)
    let home = FileManager.default.temporaryDirectory.appending(
      path: "a h \(UUID().uuidString.prefix(8))")
    defer { try? FileManager.default.removeItem(at: home) }
    try FileManager.default.createDirectory(
      at: home.appending(path: ".cursor"), withIntermediateDirectories: true)
    (model.agentHome, model.agentProgramFolders) = (home, [])
    let cursor = try #require(model.agentConnections.first)
    #expect(model.agentConnections.count == 1 && cursor.title == "Cursor")
    #expect(await model.setConnected(true, cursor) == nil)
    #expect(await model.isConnected(cursor))
    try await snapshot(
      ConnectAgentSheet(model: model, command: model.ownCommand.path),
      named: "settings-connect-agent", width: 520, height: 660)
    #expect(await model.setConnected(false, cursor) == nil)
    #expect(await model.isConnected(cursor) == false)

    let files = FileManager.default
    let claude = home.appending(path: "bin/claude")
    try files.createDirectory(
      at: claude.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("#!/bin/sh\nexit 0\n".utf8).write(to: claude)
    try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: claude.path)
    model.agentProgramFolders = [claude.deletingLastPathComponent()]
    let code = try #require(model.agentConnections.first { $0.title == "Claude Code" })
    let link = try #require(code.skills).appending(path: model.skillFolder.lastPathComponent)
    #expect(await model.setConnected(true, code) == nil)
    #expect(try files.destinationOfSymbolicLink(atPath: link.path) == model.skillFolder.path)
    #expect(files.fileExists(atPath: link.appending(path: "SKILL.md").path))
    model.writeSkill()
    #expect(
      code.links(into: model.skillsFolder).map(\.lastPathComponent) == [link.lastPathComponent])
    #expect(await model.setConnected(false, code) == nil)
    #expect(code.links(into: model.skillsFolder).isEmpty)
  }

  @Test(.enabled(if: Locations(root: dataRoot).installed("valkey") != nil))
  func aTakenPortIsReportedAndAnotherOneCanBeUsed() async throws {
    let name = "app-tests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer {
      defaults.removePersistentDomain(forName: name)
      try? FileManager.default.removeItem(at: log)
    }
    defaults.set(16384, forKey: "valkeyPort")
    let blocker = ServiceProcess(
      ServiceCommand(
        executable: URL(filePath: "/usr/bin/nc"), arguments: ["-lk", "127.0.0.1", "16384"],
        log: log))
    try await blocker.start()
    for _ in 0..<50 where !somethingListens(on: 16384) {
      try await Task.sleep(for: .milliseconds(100))
    }
    let model = AppModel(defaults: defaults, dataRoot: Self.dataRoot)
    let valkey = try #require(model.services.first { $0.kind == .valkey })
    model.selection = .service(valkey.id)
    await valkey.toggle()
    #expect(valkey.takenPort == 16384)
    #expect(model.freePort(insteadOf: 16384) == 16385)
    try await snapshot(MainView(model: model), named: "main-port-taken")
    let changed = try #require(await model.setPort(16385, of: valkey))
    #expect(model.selectedService === changed)
    await changed.toggle()
    await wait(for: "Running on port 16385", of: changed)
    #expect(changed.status == "Running on port 16385")
    #expect(changed.takenPort == nil)
    await model.stopAll()
    await blocker.stop()
  }

  @Test(.enabled(if: FileManager.default.fileExists(atPath: catalogFolder.path)))
  func anInstalledLineMovesToANewerVersionAndRunsAgain() async throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appending(path: "app tests \(UUID().uuidString)")
    let name = "app-tests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer {
      defaults.removePersistentDomain(forName: name)
      try? files.removeItem(at: root)
    }
    let newest = try #require(Locations(root: Self.dataRoot).installed("valkey"))
    let earlier = root.appending(path: "programs/valkey-9.0.0")
    try files.createDirectory(
      at: earlier.deletingLastPathComponent(), withIntermediateDirectories: true)
    try files.copyItem(at: newest.directory, to: earlier)
    defaults.set(16386, forKey: "valkeyPort")
    let model = AppModel(defaults: defaults, dataRoot: root, catalogFolder: Self.catalogFolder)
    let valkey = try #require(model.services.first)
    #expect(valkey.version == "9.0.0")
    #expect(!model.offers.contains { $0.kind == .valkey })
    await valkey.toggle()
    await wait(for: "Running on port 16386", of: valkey)
    let entry = try #require(model.update(for: .valkey, version: "9.0.0"))
    #expect(model.availableUpdates == ["Valkey \(entry.version)"])
    #expect(model.updates.map(\.shown) == [.service(valkey.id)])
    #expect(model.updates.first?.words == "Version \(entry.version) is available")
    model.selection = .section(.services)
    try await snapshot(MainView(model: model), named: "main-section-services-update")
    model.selection = .home
    try await snapshot(
      MainView(model: model), named: "main-home-update", height: 900, settle: .seconds(1))
    model.selection = .service(valkey.id)
    try await snapshot(MainView(model: model), named: "main-update")
    await model.update(.valkey, from: "9.0.0", to: entry)
    #expect(model.installFailure == nil)
    let updated = try #require(model.services.first)
    #expect(model.services.count == 1 && updated.version == newest.version)
    #expect(model.update(for: .valkey, version: updated.version) == nil)
    #expect(model.availableUpdates.isEmpty)
    await wait(for: "Running on port 16386", of: updated)
    #expect(updated.status == "Running on port 16386")
    #expect(!files.fileExists(atPath: earlier.path))
    try Data("0".utf8).write(to: updated.program.directory.appending(path: Locations.buildFile))
    let rebuilt = try #require(model.update(for: .valkey, version: updated.version))
    #expect(rebuilt.version == updated.version)
    try await snapshot(MainView(model: model), named: "main-update-rebuilt")
    await model.update(.valkey, from: updated.version, to: rebuilt)
    #expect(model.installFailure == nil)
    let again = try #require(model.services.first)
    await wait(for: "Running on port 16386", of: again)
    #expect(again.status == "Running on port 16386" && again.program.build == rebuilt.build)
    #expect(model.update(for: .valkey, version: again.version) == nil)
    await model.stopAll()
  }

  @Test(
    .enabled(
      if: Locations(root: dataRoot).installed("httpd") != nil
        && Locations(root: dataRoot).installed("php") != nil
        && FileManager.default.fileExists(atPath: catalogFolder.path)))
  func aNewerBuildOfTheSamePHPReplacesTheRunningOne() async throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appending(path: "a b \(UUID().uuidString.prefix(8))")
    let folder = root.appending(path: "site files")
    try files.createDirectory(at: folder, withIntermediateDirectories: true)
    try files.createDirectory(
      at: root.appending(path: "programs"), withIntermediateDirectories: true)
    let built = Locations(root: Self.dataRoot)
    let php = try #require(built.installed("php"))
    for program in [try #require(built.installed("httpd")), php] {
      try files.copyItem(
        at: program.directory,
        to: root.appending(path: "programs/\(program.directory.lastPathComponent)"))
    }
    try Data("0".utf8).write(
      to: root.appending(path: "programs/php-\(php.version)/\(Locations.buildFile)"))
    try Data("<?php echo posix_getppid();".utf8).write(to: folder.appending(path: "index.php"))
    let suite = "app-tests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    for (key, port) in [("httpdPort", 16470), ("httpsPort", 16471), ("phpPort", 16670)] {
      defaults.set(port, forKey: key)
    }
    defer {
      defaults.removePersistentDomain(forName: suite)
      try? files.removeItem(at: root)
    }
    let model = AppModel(defaults: defaults, dataRoot: root, catalogFolder: Self.catalogFolder)
    let web = try #require(model.webService)
    var site = Site(name: "apptest-rebuilt", folder: folder, php: PHP.line(of: php))
    let worker = SiteCommand(name: "Worker", command: "sleep 300", runs: true)
    site.commands = [worker]
    #expect(await model.addSite(site), "\(model.siteFailure ?? "")")
    await wait(for: "Running on port 16470", of: web)
    let workerFile = root.appending(path: "run/command-\(WebServer.commandID(site, worker)).pid")
    let workerNow = {
      (try? String(contentsOf: workerFile, encoding: .utf8))?.split(separator: " ").first
        .map(String.init)
    }
    for _ in 0..<50 where workerNow() == nil { try? await Task.sleep(for: .milliseconds(100)) }
    let workerEarlier = try #require(workerNow())
    let reach = [
      "--cacert", root.appending(path: "certs/authority.pem").path, "--resolve",
      "apptest-rebuilt.local:16471:127.0.0.1", "https://apptest-rebuilt.local:16471/",
    ]
    let asked = { () async -> Int? in
      for _ in 0..<50 {
        if let answer = try? await self.curl(reach), let parent = Int(answer) { return parent }
        try? await Task.sleep(for: .milliseconds(200))
      }
      return nil
    }
    let earlier = try #require(await asked())
    let entry = try #require(model.update(for: .php, version: php.version))
    #expect(entry.version == php.version)
    await model.update(.php, from: php.version, to: entry)
    #expect(model.installFailure == nil)
    #expect(model.update(for: .php, version: php.version) == nil)
    #expect(Locations(root: root).installed("php")?.build == entry.build)
    var later = await asked()
    for _ in 0..<50 where later == earlier {
      try? await Task.sleep(for: .milliseconds(200))
      later = await asked()
    }
    #expect(later != nil && later != earlier)
    for _ in 0..<50 where workerNow() == nil || workerNow() == workerEarlier {
      try? await Task.sleep(for: .milliseconds(100))
    }
    #expect(workerNow() != nil && workerNow() != workerEarlier)
    await model.stopAll()
  }

  @Test(.enabled(if: FileManager.default.fileExists(atPath: catalogFolder.path)))
  func theListsFolderIsRememberedForAnOpeningWithoutOne() throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appending(path: "a l \(UUID().uuidString.prefix(8))")
    let suite = "app-tests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer {
      defaults.removePersistentDomain(forName: suite)
      try? files.removeItem(at: root)
    }
    #expect(!AppModel(defaults: defaults, dataRoot: root).hasCatalog)
    let given = AppModel(defaults: defaults, dataRoot: root, catalogFolder: Self.catalogFolder)
    #expect(given.hasCatalog && !given.offers.isEmpty)
    let later = AppModel(defaults: defaults, dataRoot: root)
    #expect(later.hasCatalog && later.offers.map(\.id) == given.offers.map(\.id))
    defaults.set(root.appending(path: "gone").path, forKey: "catalogFolder")
    #expect(!AppModel(defaults: defaults, dataRoot: root).hasCatalog)
  }

  @Test func theHostedListIsKeptAndReadWhenNoFolderIsGiven() async throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appending(path: "a h \(UUID().uuidString.prefix(8))")
    let suite = "app-tests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer {
      defaults.removePersistentDomain(forName: suite)
      try? files.removeItem(at: root)
    }
    let model = AppModel(defaults: defaults, dataRoot: root)
    #expect(model.listAddress?.scheme == "https" && model.offers.isEmpty)
    let hosted = root.appending(path: "hosted.json")
    try files.createDirectory(at: root, withIntermediateDirectories: true)
    try Data(
      """
      [{"name": "valkey", "version": "9.9.9", "build": 1, "size": 5, "minimumMacOS": "26.0",
        "architecture": "arm64", "licence": "BSD-3-Clause",
        "parts": [{"url": "https://example.com/valkey.tar.gz", "size": 5, "sha256": "00"}]}]
      """.utf8
    ).write(to: hosted)
    model.listAddress = hosted
    await model.followList()
    #expect(model.offers.isEmpty)
    let secret = Curve25519.Signing.PrivateKey()
    try Data(secret.signature(for: Data(contentsOf: hosted)).base64EncodedString().utf8)
      .write(to: hosted.appendingPathExtension("sig"))
    model.listKey = secret.publicKey.rawRepresentation.base64EncodedString()
    model.listChecked = .distantPast
    await model.followList()
    #expect(model.hasCatalog && model.offers.map(\.id) == ["valkey-9.9.9"])
    try Data("gone".utf8).write(to: hosted)
    model.listChecked = .distantPast
    await model.followList()
    #expect(model.offers.map(\.id) == ["valkey-9.9.9"])
    #expect(model.listChecked.distance(to: .now) > 5 * 3600)
  }

  @Test func theTerminalSwitchAddsAndRemovesOneLineInTheShellProfile() async throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appending(path: "a z \(UUID().uuidString.prefix(8))")
    let suite = "app-tests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer {
      defaults.removePersistentDomain(forName: suite)
      try? files.removeItem(at: root)
    }
    try files.createDirectory(at: root, withIntermediateDirectories: true)
    let profile = root.appending(path: "zshrc")
    try "alias ll='ls -l'\n".write(to: profile, atomically: true, encoding: .utf8)
    let model = AppModel(defaults: defaults, dataRoot: root, shellProfile: profile)
    #expect(!model.usesTerminal)
    #expect(model.commands == [appName.lowercased()])
    model.setUsesTerminal(true)
    #expect(model.usesTerminal && model.terminalFailure == nil)
    let line = "export PATH=\"\(model.launcherFolder.path):$PATH\""
    #expect(try String(contentsOf: profile, encoding: .utf8).contains(line))
    #expect(AppModel(defaults: defaults, dataRoot: root, shellProfile: profile).usesTerminal)
    try await snapshot(
      TerminalSettings(model: model), named: "settings-terminal", width: 560, height: 460)
    try await snapshot(
      GeneralSettings(model: model), named: "settings-general", width: 560, height: 460)
    model.setUsesTerminal(false)
    #expect(!model.usesTerminal)
    #expect(try String(contentsOf: profile, encoding: .utf8) == "alias ll='ls -l'\n")
  }

  @Test func checkSetupReportsFourChecksAndTheCommandIsWritten() async throws {
    let root = FileManager.default.temporaryDirectory
      .appending(path: "app tests \(UUID().uuidString)")
    let name = "app-tests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer {
      defaults.removePersistentDomain(forName: name)
      try? FileManager.default.removeItem(at: root)
    }
    defaults.set(16493, forKey: "httpdPort")
    defaults.set(16494, forKey: "httpsPort")
    let path = "/usr/bin:\(Launchers.folder(in: Locations(root: root)).path)"
    let model = AppModel(defaults: defaults, dataRoot: root, shellPath: { path })
    await model.checkSetup()
    #expect(model.setupChecks.map(\.passed) == [true, false, true, true])
    #expect(model.setupChecks.first?.title == "Ports 16493 and 16494")
    model.noticePermission = .notAsked
    await model.checkSetup()
    #expect(model.setupChecks.map(\.passed) == [true, false, true, true, false])
    #expect(model.setupChecks.last == Notices.check(.notAsked))
    #expect(model.setupChecks.filter(\.needsAttention).count == 1)
    model.settingsTab = .checkSetup
    try await snapshot(
      SettingsView(model: model), named: "settings-check-setup", width: 560, height: 620)
    let command = model.launcherFolder.appending(path: appName.lowercased())
    #expect(FileManager.default.isExecutableFile(atPath: command.path))
  }

  @Test(.enabled(if: FileManager.default.fileExists(atPath: catalogFolder.path)))
  func addServiceInstallsFromTheListAndShowsTheService() async throws {
    let root = FileManager.default.temporaryDirectory
      .appending(path: "app tests \(UUID().uuidString)")
    let name = "app-tests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer {
      defaults.removePersistentDomain(forName: name)
      try? FileManager.default.removeItem(at: root)
    }
    let model = AppModel(defaults: defaults, dataRoot: root, catalogFolder: Self.catalogFolder)
    #expect(model.services.isEmpty)
    let basics: Set = ["httpd", "mysql", "valkey", "adminer", "mailpit", "php", "composer", "node"]
    #expect(Set(model.basics.map(\.kind.id)) == basics)
    #expect(
      Set(model.moreToStartWith.map(\.kind.id))
        == ["postgresql", "nginx", "phpmyadmin", "python", "uv"])
    let offered = (model.basics + model.moreToStartWith).map(\.kind.id)
    #expect(Set(offered).count == offered.count)
    #expect(model.basics.contains { $0.title == "MySQL 8.4" })
    let php = try #require(model.basics.first { $0.kind == .php })
    #expect(model.extensionNote(of: php) == nil)
    try await snapshot(MainView(model: model), named: "main-empty")
    try await snapshot(
      MainView(model: model), named: "main-empty-smallest", width: 760, height: 428)
    try await snapshot(WelcomeView(model: model), named: "welcome", width: 620, height: 1280)
    #expect(
      model.toolRows.map(\.id) == ["adminer", "phpmyadmin", "phpcacheadmin", "mailpit", "pgweb"])
    #expect(model.toolRows.allSatisfy { !$0.isInstalled })
    if let tool = model.offers.first(where: { $0.kind == .phpMyAdmin }) {
      model.selection = .tool("phpmyadmin")
      try await snapshot(MainView(model: model), named: "main-tool-get")
      await model.install(tool)
      #expect(model.installFailure == nil)
      #expect(model.selection == .tool("phpmyadmin"))
      #expect(model.toolRows.filter(\.isInstalled).map(\.id) == ["phpmyadmin"])
      #expect(model.webTool(.phpMyAdmin) == nil)
      try await snapshot(MainView(model: model), named: "main-tool-needs-php")
    }
    let offer = try #require(model.offers.first { $0.kind.id == "valkey" })
    #expect(offer.title == "Valkey 9")
    let languages = Set(model.offers(for: .language).map(\.kind.id))
    let known = Set(["php", "node", "composer"] + ServiceKind.runtimes.map(\.kind.id))
    #expect(languages.isSubset(of: known) && languages.contains("php"))
    #expect(
      model.offers(for: .service).allSatisfy {
        [.webServer, .database, .cache, .store].contains($0.kind.category)
      })
    try await snapshot(
      AddServiceSheet(model: model, adding: .language), named: "add-language", width: 520,
      height: 560)
    try await snapshot(
      AddServiceSheet(model: model, adding: .service), named: "add-service", width: 520,
      height: 560)
    let programs = model.programs(for: .service) + model.programs(for: .language)
    #expect(Set(programs.map(\.id)).count == programs.count)
    #expect(programs.allSatisfy { $0.installed.isEmpty && !$0.offers.isEmpty })
    #expect(programs.first { $0.kind == .php }?.first?.id == php.id)
    #expect(programs.first { $0.kind == .mysql }?.first?.title == "MySQL 8.4")
    #expect(
      programs.first { $0.kind == .postgresql }?.first?.id
        == model.offers.first { $0.kind == .postgresql }?.id)
    #expect(
      ServiceKind.grouped(model.programs(for: .service), by: \.kind).map(\.title)
        == ["Web Servers", "Databases", "Caches", "Stores"])
    await model.install(try #require(programs.first { $0.kind == .valkey }?.first))
    #expect(model.installFailure == nil)
    #expect(model.services.map(\.id) == ["valkey-9"])
    #expect(model.selectedService?.title == "Valkey 9")
    #expect(!model.offers.contains { $0.kind.id == "valkey" })
    #expect(!model.basics.contains { $0.kind.id == "valkey" })
    if let composer = model.offers.first(where: { $0.kind == .composer }) {
      await model.install(composer)
      #expect(model.installFailure == nil)
      #expect(model.composerVersion == composer.entry.version)
      #expect(!model.offers.contains { $0.kind == .composer })
      #expect(model.services.map(\.id) == ["valkey-9"])
    }
    if let node = model.offers.first(where: { $0.kind == .node }) {
      #expect(node.title == "Node.js 26")
      await model.install(node)
      #expect(model.installFailure == nil)
      #expect(model.nodeVersions == [node.entry.version])
      #expect(!model.basics.contains { $0.kind == .node })
      #expect(model.selection == .language("node-26"))
      #expect(model.services.map(\.id) == ["valkey-9"])
      let said = try await run(model.launcherFolder.appending(path: "node"), ["-p", "1 + 1"])
      #expect(said == "2\n")
      try await snapshot(MainView(model: model), named: "main-node")
    }
    let titles = model.offers.map(\.title)
    #expect(titles.contains("PHP 8.5"))
    #expect(titles.contains("MySQL 8.4"))
    #expect(Set(titles).count == titles.count)
    let valkey = try #require(model.services.first { $0.id == "valkey-9" })
    #expect(model.canRemove(.valkey, version: valkey.version))
    model.selection = .service(valkey.id)
    try await snapshot(MainView(model: model), named: "main-remove-version", height: 900)
    await model.remove(.valkey, version: valkey.version)
    #expect(model.services.isEmpty && model.selection == .home)
    #expect(Locations(root: root).installed("valkey") == nil)
    #expect(model.offers.contains { $0.kind.id == "valkey" })
  }

  @Test(.enabled(if: Locations(root: dataRoot).installed("postgresql") != nil))
  func removeEverythingExportsTheDatabasesAndLeavesNoFolder() async throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appending(path: "r e \(UUID().uuidString.prefix(8))")
    let export = files.temporaryDirectory.appending(path: "export \(UUID().uuidString.prefix(8))")
    for folder in [root, export] {
      try files.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    try files.createSymbolicLink(
      at: root.appending(path: "programs"),
      withDestinationURL: Self.dataRoot.appending(path: "programs"))
    let suite = "app-tests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    for (key, port) in [
      ("mysqlPort", 16327), ("httpdPort", 16531), ("httpsPort", 16532), ("phpPort", 16660),
      ("postgresqlPort", 16326), ("mariadbPort", 16328), ("nginxPort", 16516),
    ] {
      defaults.set(port, forKey: key)
    }
    defer {
      defaults.removePersistentDomain(forName: suite)
      for folder in [root, export] { try? files.removeItem(at: folder) }
    }
    let profile = export.appending(path: "zshrc")
    let fish = Shell(id: "fish", file: export.appending(path: "conf.d/app.fish"))
    let model = AppModel(
      defaults: defaults, dataRoot: root, shellProfile: profile, otherShells: [fish])
    model.setUsesTerminal(true)
    model.setUses(true, fish)
    #expect(model.usesTerminal && model.uses(fish))
    let server = try #require(model.databaseServers.first { $0.kind == .postgresql })
    let id = server.id
    await server.toggle()
    await wait(for: "Running on port 16326", of: server)
    await server.createDatabase("apptest_keep")
    #expect(server.databaseFailure == nil)
    await model.measureStorage()
    #expect(model.storage.count == 4)
    let isRemoved = await model.removeEverything(exportingTo: export)
    #expect(isRemoved, "\(model.removalFailure ?? "")")
    await model.stopAll()
    #expect(model.removalFailure == nil && model.isRemoved && model.services.isEmpty)
    #expect(!files.fileExists(atPath: root.path))
    #expect(files.fileExists(atPath: export.appending(path: "\(id)-apptest_keep.sql.gz").path))
    #expect(!model.usesTerminal && !files.fileExists(atPath: fish.file.path))
    #expect(defaults.object(forKey: "postgresqlPort") == nil)
    #expect(Locations(root: Self.dataRoot).installed("postgresql") != nil)
    for port in [16326, 16327, 16328] {
      #expect((try? await curl(["--max-time", "1", "telnet://127.0.0.1:\(port)"])) == nil)
    }
  }

  @Test(.enabled(if: Locations(root: dataRoot).installed("httpd") != nil))
  func aNewSiteIsServedOverHTTPSAndCanBeRemoved() async throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appending(path: "a s \(UUID().uuidString.prefix(8))")
    let folder = root.appending(path: "site files")
    try files.createDirectory(at: folder, withIntermediateDirectories: true)
    try files.createSymbolicLink(
      at: root.appending(path: "programs"),
      withDestinationURL: Self.dataRoot.appending(path: "programs"))
    try Data("it works".utf8).write(to: folder.appending(path: "index.html"))
    let suite = "app-tests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defaults.set(16483, forKey: "httpdPort")
    defaults.set(16484, forKey: "httpsPort")
    defaults.set(16600, forKey: "phpPort")
    defaults.set(16513, forKey: "nginxPort")
    defer {
      defaults.removePersistentDomain(forName: suite)
      try? files.removeItem(at: root)
    }

    let model = AppModel(defaults: defaults, dataRoot: root)
    let web = try #require(model.webService)
    var thrown: (any Error)?
    do { try await addServeAndRemoveASite(model, web, folder) } catch { thrown = error }
    await model.stopAll()
    #expect(web.status == "Stopped")
    if let thrown { throw thrown }
  }

  func addServeAndRemoveASite(_ model: AppModel, _ web: ServiceModel, _ folder: URL) async throws {
    #expect(model.sites.isEmpty)
    #expect(!web.isRunning)
    #expect(model.menuBarImage.hasPrefix("menu-bar-idle"))
    #expect(model.menuBarTitle.hasPrefix("\(appName), nothing is running"))
    try await snapshot(NewSiteSheet(model: model), named: "new-site", width: 560, height: 700)

    #expect(await !model.addSite(Site(name: "Not Valid", folder: folder)))
    #expect(model.siteFailure != nil)
    #expect(await model.addSite(Site(name: "apptest-site", folder: folder)))
    #expect(model.siteFailure == nil)
    #expect(model.selectedSite?.address == "apptest-site.local")
    await wait(for: "Running on port 16483", of: web)
    #expect(web.status == "Running on port 16483")
    let address = try #require(model.selectedSite.flatMap(model.address(of:)))
    #expect(address.absoluteString == "https://apptest-site.local:16484")
    let trusting = [
      "--cacert", folder.deletingLastPathComponent().appending(path: "certs/authority.pem").path,
    ]
    let direct = ["--resolve", "apptest-site.local:16484:127.0.0.1"]
    #expect(try await curl(trusting + direct + [address.absoluteString]) == "it works")
    #expect(!model.certificateIsTrusted)
    try await snapshot(MainView(model: model), named: "main-site")
    try await snapshot(MainView(model: model), named: "main-site-dark", appearance: .darkAqua)

    let network = LocalNetwork.address()?.map(String.init).joined(separator: ".")
    let asAnotherDevice = network.map {
      ["--interface", $0, "-H", "Host: apptest-site.local", "http://127.0.0.1:16483/"]
    }
    await model.change("apptest-site") { $0.shared = true }
    #expect(model.sites.first { $0.name == "apptest-site" }?.isShared == true)
    #expect(model.openToOthers.map(\.name) == ["apptest-site"])
    #expect(model.runningSummary == "1 site and 1 service running")
    #expect(!model.menuBarImage.contains("idle") && !model.menuBarTitle.contains("nothing"))
    #expect(model.troubles.filter { $0.shown != nil }.isEmpty)
    if let asAnotherDevice { #expect(try await curl(asAnotherDevice) == "it works") }
    try await snapshot(MainView(model: model), named: "main-site-shared", height: 1300)
    #expect(
      model.certificateAddress
        == "http://apptest-site.local:16483\(WebServer.deviceCertificatePath)")
    model.settingsTab = .network
    try await snapshot(
      SettingsView(model: model), named: "settings-network-shared", width: 620, height: 920)
    let shown = model.selection
    model.selection = .section(.sites)
    try await snapshot(MainView(model: model), named: "main-section-sites-shared", height: 1100)
    model.selection = .home
    try await snapshot(MainView(model: model), named: "main-home-site", height: 2300)
    try await snapshot(
      MainView(model: model), named: "main-home-site-dark", width: 1000, height: 900,
      appearance: .darkAqua)
    try await snapshot(
      MainView(model: model), named: "main-home-site-widest", width: 1900, height: 1300)
    model.selection = shown
    await model.change("apptest-site") { $0.shared = nil }
    #expect(model.sites.first { $0.name == "apptest-site" }?.isShared == false)
    #expect(model.openToOthers.isEmpty)
    if let asAnotherDevice {
      await #expect(throws: (any Error).self) { try await curl(asAnotherDevice) }
    }
    try await snapshot(MainView(model: model), named: "main-site-wide", width: 1400, height: 800)
    try await snapshot(
      MainView(model: model), named: "main-site-widest", width: 1900, height: 900)

    let served = try #require(self.model(model, siteNamed: "apptest-site"))
    #expect(!model.hasPublicLink(served) && model.publicLinks.isEmpty)
    let tunnel = folder.deletingLastPathComponent().appending(path: "cloudflared")
    try Data(
      """
      #!/bin/sh
      echo "$@" >"$0.arguments"
      echo 'INF |  https://quiet-apptest-words.trycloudflare.com  |' >&2
      exec /bin/sleep 300

      """.utf8
    ).write(to: tunnel)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tunnel.path)
    model.tunnelProgram = tunnel
    await model.openPublicLink(for: served)
    #expect(
      model.publicLinks[served.name]?.address?.absoluteString
        == "https://quiet-apptest-words.trycloudflare.com")
    #expect(model.hasPublicLink(served))
    #expect(model.openToOthers.map(\.name) == [served.name])
    #expect(MenuBarMenu.words(isShared: true, hasLink: true).hasSuffix("network, public link"))
    let asked = try String(contentsOf: tunnel.appendingPathExtension("arguments"), encoding: .utf8)
    #expect(asked.contains("--url https://127.0.0.1:16484"))
    #expect(asked.contains("--http-host-header apptest-site.local"))
    #expect(asked.contains("--origin-server-name apptest-site.local --origin-ca-pool "))
    try await snapshot(MainView(model: model), named: "main-site-public-link", height: 1400)
    var told: [Notice] = []
    AppModel.tells = { told.append($0) }
    defer { AppModel.tells = nil }
    await model.publicLinks[served.name]?.process.signal(SIGKILL)
    for _ in 0..<50 where model.publicLinks[served.name]?.failure == nil {
      try await Task.sleep(for: .milliseconds(100))
    }
    #expect(told == [.linkEnded(served)])
    #expect(told.first?.title == "The public link of apptest-site ended")
    let (onSite, opened) = (model.selection, Counter())
    model.showWindow = { opened.count += 1 }
    await model.answer(notice: "log", site: nil, service: web.id, log: web.log.path)
    #expect(model.selection == .logs && model.wantedLog?.path == web.log.path)
    model.wantedLog = nil
    await model.answer(notice: "", site: served.name, service: nil, log: nil)
    #expect(model.selection == .site(served.name) && opened.count == 2)
    model.selection = onSite
    await model.stop(served)
    #expect(model.publicLinks.isEmpty && !model.hasPublicLink(served))
    await model.answer(notice: "start", site: served.name, service: nil, log: nil)
    #expect(model.status(of: served).level == .running && opened.count == 2)
    #expect(await model.start(served))
    model.tunnelProgram = URL(filePath: "/usr/bin/false")
    await model.openPublicLink(for: served)
    #expect(model.publicLinks[served.name]?.failure != nil && !model.hasPublicLink(served))
    await model.closePublicLink(for: served.name)
    model.tunnelProgram = nil
    try await snapshot(MainView(model: model), named: "main-site-no-tunnel", height: 1400)

    let named = { (name: String) in self.model(model, siteNamed: name) }
    await model.rename(try #require(named("apptest-site")), to: "adminer")
    #expect(model.siteFailure != nil && named("apptest-site") != nil)
    await model.rename(try #require(named("apptest-site")), to: " Apptest-Moved.local")
    #expect(named("apptest-site") == nil && named("apptest-moved") != nil)
    #expect(model.selection == .site("apptest-moved"))
    let moved = ["--resolve", "apptest-moved.local:16484:127.0.0.1"]
    #expect(try await curl(trusting + moved + ["https://apptest-moved.local:16484/"]) == "it works")
    await model.rename(try #require(named("apptest-moved")), to: "apptest-site")
    #expect(named("apptest-site") != nil && model.siteFailure == nil)

    #expect(await !model.addSite(Site(name: "apptest-site", folder: folder)))
    #expect(model.siteFailure == "A site named apptest-site already exists.")

    if let line = model.phpLines.first {
      let webRoot = folder.appending(path: "public")
      try FileManager.default.createDirectory(at: webRoot, withIntermediateDirectories: true)
      try Data("<?php echo 'php ', PHP_MAJOR_VERSION, '.', PHP_MINOR_VERSION;".utf8)
        .write(to: webRoot.appending(path: "index.php"))
      var suggested = model.suggestion(for: folder)
      #expect(suggested.webRoot == "public")
      #expect(suggested.php == line)
      suggested.name = "apptest-site"
      #expect(await model.save(suggested))
      #expect(model.siteFailure == nil)
      #expect(try await curl(trusting + direct + [address.absoluteString]) == "php \(line)")
      #expect(
        FileManager.default.isExecutableFile(
          atPath: model.launcherFolder.appending(path: "php").path))
      #expect(
        FileManager.default.isExecutableFile(
          atPath: model.launcherFolder.appending(path: "composer").path)
          == (model.composerVersion != nil))
      try await snapshot(MainView(model: model), named: "main-site-php")
      model.phpOptions.memoryMegabytes = 1024
      model.phpOptions.usesXdebug = true
      try Data("<?php echo ini_get('memory_limit'), (int) extension_loaded('xdebug');".utf8)
        .write(to: webRoot.appending(path: "index.php"))
      var limits = ""
      for _ in 0..<50 where limits != "1024M1" {
        limits = (try? await curl(trusting + direct + [address.absoluteString])) ?? ""
        try await Task.sleep(for: .milliseconds(100))
      }
      #expect(limits == "1024M1")
      try Data("<?php usleep(900000); echo 'slow';".utf8)
        .write(to: webRoot.appending(path: "slow.php"))
      #expect(
        try await curl(trusting + direct + ["\(address.absoluteString)/slow.php?x=1"]) == "slow")
      let times = await model.slowestRequests(of: try #require(named("apptest-site")))
      #expect(
        times.requests > 1 && times.slowest.first?.path == "/slow.php", "\(times.slowest)")
      #expect((times.slowest.first?.longest ?? .zero) >= .milliseconds(900))
      try await snapshot(MainView(model: model), named: "main-site-requests", height: 2700)
      model.selection = .language("php-\(line)")
      try await snapshot(MainView(model: model), named: "main-php", height: 1300)
      model.selection = .site("apptest-site")

      if let nginx = model.services.first(where: { $0.kind == .nginx }) {
        #expect(nginx.port == 16513 && !nginx.isRunning)
        try Data("<?php echo $_SERVER['SERVER_SOFTWARE'], ' ', getenv('APPTEST') ?: '-';".utf8)
          .write(to: webRoot.appending(path: "index.php"))
        await model.change("apptest-site") {
          $0.server = "nginx"
          $0.environment = ["APPTEST": "yes"]
          $0.commands = [
            SiteCommand(name: "Queue worker", command: "sleep 60", runs: true),
            SiteCommand(name: "Scheduler", command: "sleep 61"),
          ]
        }
        #expect(model.siteFailure == nil)
        var said = ""
        for _ in 0..<50 where said != "nginx yes" {
          said = (try? await curl(trusting + direct + [address.absoluteString])) ?? ""
          try await Task.sleep(for: .milliseconds(100))
        }
        #expect(said == "nginx yes")
        let site = try #require(named("apptest-site"))
        let commands = try #require(site.commands)
        for _ in 0..<50 where model.status(of: commands[0], in: site) != "Running" {
          try await Task.sleep(for: .milliseconds(100))
        }
        #expect(model.status(of: commands[0], in: site) == "Running")
        #expect(model.status(of: commands[1], in: site) == "Stopped")
        #expect(model.logSources.contains { $0.title == "apptest-site-queue-worker.log" })
        await wait(for: "Running on port 16513", of: nginx)
        #expect(nginx.status == "Running on port 16513")
        try await snapshot(
          MainView(model: model), named: "main-site-nginx", width: 1000, height: 1500)
        try await snapshot(
          RulesSheet(model: model, site: site), named: "site-rules", width: 560, height: 400)
        model.selection = .service(nginx.id)
        try await snapshot(MainView(model: model), named: "main-nginx")
        model.selection = .site("apptest-site")
        await model.change("apptest-site") { $0.rules = "no_such_directive on;" }
        #expect(model.siteFailure?.hasPrefix("nginx does not accept its settings") == true)
        #expect(named("apptest-site")?.rules == nil)
        await model.change("apptest-site") {
          ($0.server, $0.environment, $0.commands) = (nil, nil, nil)
        }
        #expect(model.siteFailure == nil)
        #expect(model.status(of: commands[0], in: site) == "Starts with the site")
      }
    }

    async let first: Void = model.change("apptest-site") {
      $0.extraNames = ["api.apptest-site.local"]
    }
    async let second: Void = model.change("apptest-site") { $0.php = nil }
    _ = await (first, second)
    let changed = try #require(model.sites.first)
    #expect(changed.extraNames == ["api.apptest-site.local"] && changed.php == nil)
    #expect(model.siteFailure == nil)

    if let line = model.phpLines.first {
      let app = folder.deletingLastPathComponent().appending(path: "app site")
      try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
      try Data("{}".utf8).write(to: app.appending(path: "package.json"))
      let suggested = model.suggestion(for: app)
      #expect(suggested.proxy == 4100 || suggested.proxy.map { $0 > 4100 } == true)
      #expect(suggested.commands?.first?.command == "npm run dev -- --port $PORT")
      try Data("<?php echo 'app ', $_SERVER['HTTP_X_FORWARDED_PROTO'] ?? '-';".utf8)
        .write(to: app.appending(path: "index.php"))
      var site = Site(name: "apptest-app", folder: app, proxy: 16515)
      site.commands = [
        SiteCommand(name: "Server", command: "php\(line) -S 127.0.0.1:$PORT", runs: true)
      ]
      site.environment = ["PORT": "16515"]
      #expect(await model.addSite(site))
      #expect(model.siteFailure == nil)
      var said = ""
      let there = ["--resolve", "apptest-app.local:16484:127.0.0.1"]
      for _ in 0..<50 where said != "app https" {
        said = (try? await curl(trusting + there + ["https://apptest-app.local:16484/"])) ?? ""
        try await Task.sleep(for: .milliseconds(100))
      }
      #expect(said == "app https")
      try await snapshot(MainView(model: model), named: "main-site-app", width: 1000, height: 1200)
      await model.removeSite(try #require(named("apptest-app")))
      #expect(!somethingListens(on: 16515))
      model.selection = .site("apptest-site")
    }

    let parent = folder.deletingLastPathComponent().appending(path: "made here")
    let made = { (origin: SiteOrigin, name: String) in
      await model.createSite(
        named: name, from: origin, in: parent, php: nil, server: nil, newDatabaseOn: nil)
    }
    #expect(await !made(.template(.php, version: nil), "Not Valid"))
    #expect(await made(.template(.php, version: nil), "apptest-made"))
    #expect(model.siteFailure == nil && model.siteWork == nil)
    let fresh = try #require(named("apptest-made"))
    #expect(fresh.webRoot == "public" && fresh.php == model.phpLines.first)
    if fresh.php != nil {
      let there = ["--resolve", "apptest-made.local:16484:127.0.0.1"]
      #expect(
        try await curl(trusting + there + ["https://apptest-made.local:16484/"])
          .hasPrefix("It works. PHP "))
    }
    #expect(await !made(.template(.php, version: nil), "apptest-made"))
    #expect(await made(.git(fresh.folder.path), "apptest-cloned") == false)
    #expect(model.siteFailure != nil)
    await model.removeSite(fresh)
    model.selection = .site("apptest-site")

    let original = try #require(model.selectedSite)
    #expect(await !model.duplicate(original, as: "apptest-site"))
    #expect(await model.duplicate(original, as: "apptest-twin"))
    let twin = try #require(named("apptest-twin"))
    #expect(twin.folder.lastPathComponent == "apptest-twin" && twin.php == original.php)
    let twinAt = ["--resolve", "apptest-twin.local:16484:127.0.0.1"]
    try Data("the copy".utf8).write(to: twin.documentRoot.appending(path: "copy.txt"))
    var twinSays = ""
    for _ in 0..<50 where twinSays != "the copy" {
      do {
        twinSays = try await curl(
          trusting + twinAt + ["https://apptest-twin.local:16484/copy.txt"])
      } catch {
        twinSays = "\(error)"
        try await Task.sleep(for: .milliseconds(100))
      }
    }
    #expect(twinSays == "the copy")
    #expect(
      !FileManager.default.fileExists(
        atPath: original.documentRoot.appending(path: "copy.txt").path))
    model.saveSetup(of: twin)
    #expect(model.siteFailure == nil)
    await model.removeSite(twin)
    let read = model.suggestion(for: twin.folder)
    #expect(read.name == "apptest-twin" && read.php == twin.php && read.webRoot == twin.webRoot)
    try FileManager.default.removeItem(at: twin.folder)
    let merged = LogsView.merged(model.logSources)
    #expect(merged.lines.contains { $0.text.hasPrefix("apache-error.log  ") })
    #expect(merged.lines.contains { $0.text.hasPrefix("site-apptest-site-access.log  ") })
    await model.change("apptest-site") { $0.title = "My Shop" }
    #expect(model.sites.first { $0.name == "apptest-site" }?.label == "My Shop")
    model.selection = .section(.services)
    try await snapshot(MainView(model: model), named: "main-section-services", height: 1300)
    model.selection = .site("apptest-site")
    try await snapshot(MainView(model: model), named: "main-site-actions", height: 1500)

    let site = try #require(model.selectedSite)
    await model.removeSite(site)
    #expect(model.sites.isEmpty)
    await #expect(throws: (any Error).self) {
      try await curl(trusting + direct + [address.absoluteString])
    }
  }

  @Test(
    .enabled(
      if: Locations(root: dataRoot).installed("httpd") != nil
        && Locations(root: dataRoot).installed("valkey") != nil))
  func aSiteIsStartedWithWhatItUsesAndStoppedWithWhatItStarted() async throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appending(path: "a u \(UUID().uuidString.prefix(8))")
    let folders = ["one", "two"].map { root.appending(path: "site \($0)") }
    for folder in folders {
      try files.createDirectory(at: folder, withIntermediateDirectories: true)
      try Data("it works".utf8).write(to: folder.appending(path: "index.html"))
      try Data("REDIS_HOST=127.0.0.1\nREDIS_PORT=16570\n".utf8)
        .write(to: folder.appending(path: ".env"))
    }
    try files.createSymbolicLink(
      at: root.appending(path: "programs"),
      withDestinationURL: Self.dataRoot.appending(path: "programs"))
    let suite = "app-tests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    for (key, port) in [
      ("httpdPort", 16560), ("httpsPort", 16561), ("nginxPort", 16562), ("phpPort", 16860),
    ] {
      defaults.set(port, forKey: key)
    }
    defaults.set("16570", forKey: "valkeyPort")
    defer {
      defaults.removePersistentDomain(forName: suite)
      try? files.removeItem(at: root)
    }

    let model = AppModel(defaults: defaults, dataRoot: root)
    let web = try #require(model.webService)
    let valkey = try #require(model.services.first { $0.kind == .valkey })
    var thrown: (any Error)?
    do { try await startAndStopSites(model, web, valkey, folders) } catch { thrown = error }
    await model.stopAll()
    #expect(!web.isRunning && !valkey.isRunning)
    if let thrown { throw thrown }

    let reopened = AppModel(defaults: defaults, dataRoot: root)
    let one = try #require(self.model(reopened, siteNamed: "apptest-one"))
    #expect(one.startsAtOpen == true)
    #expect(self.model(reopened, siteNamed: "apptest-two")?.startsAtOpen == false)
    for _ in 0..<200 where reopened.status(of: one).level != .running {
      try await Task.sleep(for: .milliseconds(100))
    }
    #expect(reopened.status(of: one).text == "Running")
    #expect(reopened.startedSites == ["apptest-one"])
    #expect(reopened.services.first { $0.kind == .valkey }?.startedFor == ["apptest-one"])
    reopened.reopens = {}
    reopened.reopen()
    #expect(
      Set(defaults.stringArray(forKey: "ranBeforeReopening") ?? [])
        .isSuperset(of: [web.id, "site apptest-one"]))
    await reopened.stopAll()
    #expect(reopened.running.isEmpty)

    defaults.set(["site apptest-two"], forKey: "ranBeforeReopening")
    let inALanguage = AppModel(defaults: defaults, dataRoot: root)
    #expect(inALanguage.startedSites == ["apptest-one", "apptest-two"])
    #expect(defaults.object(forKey: "ranBeforeReopening") == nil)
    for _ in 0..<200 where inALanguage.status(of: one).level != .running {
      try await Task.sleep(for: .milliseconds(100))
    }
    await inALanguage.stopAll()
    #expect(inALanguage.running.isEmpty)
  }

  @Test(
    .enabled(
      if: Locations(root: dataRoot).installed("httpd") != nil
        && FileManager.default.fileExists(atPath: catalogFolder.path)))
  func aServiceASiteUsesIsInstalledFromTheList() async throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appending(path: "a m \(UUID().uuidString.prefix(8))")
    let folder = root.appending(path: "site")
    try files.createDirectory(at: folder, withIntermediateDirectories: true)
    try Data("it works".utf8).write(to: folder.appending(path: "index.html"))
    let httpd = try #require(Locations(root: Self.dataRoot).installed("httpd")).directory
    let programs = root.appending(path: "programs")
    try files.createDirectory(at: programs, withIntermediateDirectories: true)
    try files.copyItem(at: httpd, to: programs.appending(path: httpd.lastPathComponent))
    let suite = "app-tests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    for (key, port) in [
      ("httpdPort", 16741), ("httpsPort", 16742), ("nginxPort", 16743), ("phpPort", 16780),
    ] {
      defaults.set(port, forKey: key)
    }
    defer {
      defaults.removePersistentDomain(forName: suite)
      try? files.removeItem(at: root)
    }

    let model = AppModel(defaults: defaults, dataRoot: root, catalogFolder: Self.catalogFolder)
    let offer = try #require(model.offers.first { $0.kind == .memcached })
    let id = "\(offer.kind.id)-\(offer.kind.line(ofVersion: offer.entry.version))"
    defaults.set(16744, forKey: "\(id.replacing(".", with: "_"))Port")
    #expect(await model.addSite(Site(name: "apptest-missing", folder: folder)))
    await model.stopAll()
    await model.addUse(id, to: try #require(self.model(model, siteNamed: "apptest-missing")))
    let site = try #require(self.model(model, siteNamed: "apptest-missing"))
    #expect(model.status(of: site).text == "Uses \(offer.title), which is not installed")
    #expect(model.needs(of: site).map(\.id) == [id])
    #expect(model.offer(forUse: id) != nil)
    model.selection = .site(site.name)
    try await snapshot(
      MainView(model: model), named: "main-site-uses-install", width: 1000, height: 1500)
    func ask(_ words: String...) async -> ControlReply {
      await model.answer(ControlRequest(arguments: words, folder: root.path, isAgent: true))
    }
    defaults.set(true, forKey: "agentsAllowed")
    #expect(await ask("install", "memcached").text.contains("switched off for agents"))
    defaults.set(true, forKey: "agentsMayInstall")
    var asked: [String] = []
    model.asksPerson = { question, _, _ in
      asked.append(question)
      return asked.count > 1
    }
    let refused = await ask("install", "memcached")
    #expect(refused.status == 77 && refused.text == "The person at this Mac said no.")
    #expect(asked == ["An AI agent asks to install \(offer.title)"])
    #expect(model.offer(forUse: id) != nil)
    await model.installUse(id, for: site)
    #expect(model.installFailure == nil)
    defaults.set(16745, forKey: "valkey-9Port")
    let allowed = await ask("install", "valkey")
    #expect(allowed.status == 0 && asked.count == 2, "\(allowed.text)")
    #expect(model.services.contains { $0.kind == .valkey })
    #expect(await ask("install", "nothing").status == 1 && asked.count == 2)
    let memcached = try #require(model.services.first { $0.id == id })
    #expect(model.offer(forUse: id) == nil)
    #expect(await model.start(site))
    #expect(memcached.status == "Running on port 16744" && memcached.startedFor == [site.name])
    #expect(model.status(of: site).text == "Running")
    let lines = model.connectionGroups(for: site).flatMap(\.lines)
    #expect(lines.contains("MEMCACHED_PORT=16744") && lines.contains("REDIS_PORT=16745"))
    await memcached.stop()
    var added = Site(name: "apptest-added", folder: folder)
    added.uses = site.uses
    #expect(await model.addSite(added), "\(model.siteFailure ?? "")")
    #expect(memcached.isRunning && memcached.startedFor == [added.name])
    #expect(model.status(of: added).text == "Running")
    await model.stopAll()
    #expect(model.running.isEmpty)
  }

  func startAndStopSites(
    _ model: AppModel, _ web: ServiceModel, _ valkey: ServiceModel, _ folders: [URL]
  ) async throws {
    var withWorker = Site(name: "apptest-one", folder: folders[0])
    withWorker.commands = [SiteCommand(name: "Worker", command: "sleep 300", runs: true)]
    #expect(await model.addSite(withWorker))
    #expect(await model.addSite(Site(name: "apptest-two", folder: folders[1])))
    await model.stopAll()
    let one = try #require(self.model(model, siteNamed: "apptest-one"))
    let two = try #require(self.model(model, siteNamed: "apptest-two"))
    let worker = try #require(one.commands?.first)
    #expect(model.uses(of: one).map(\.id) == [valkey.id])
    #expect(model.status(of: one) == SiteStatus(level: .stopped, text: "Stopped"))
    model.selection = .site(one.name)
    try await snapshot(
      MainView(model: model), named: "main-site-stopped", width: 1000, height: 1500)
    #expect(model.connectionLines(for: one).contains("REDIS_HOST=127.0.0.1"))
    try await snapshot(
      EnvSheet(model: model, site: one), named: "site-env", width: 520, height: 640)
    #expect(model.storeGroups(for: one).allSatisfy { !$0.lines.isEmpty })

    #expect(await model.start(one))
    #expect(web.isRunning && valkey.isRunning && valkey.startedFor == [one.name])
    #expect(model.status(of: one).text == "Running")
    #expect(model.status(of: worker, in: one) == "Running")
    #expect(model.status(of: two).text == "Stopped")
    let pageOfTwo = {
      try await self.run(
        URL(filePath: "/usr/bin/curl"),
        [
          "--silent", "--insecure", "--max-time", "5", "--resolve",
          "apptest-two.local:16561:127.0.0.1", "https://apptest-two.local:16561/",
        ])
    }
    #expect(try await pageOfTwo().contains("Press Start on this site in \(appName)."))
    #expect(model.needsOnly([web, valkey], two) && !model.needsOnly([web, valkey], one))
    #expect(!model.needsOnly([web], two))
    try await snapshot(
      MainView(model: model), named: "main-site-started", width: 1000, height: 1500)
    model.selection = .section(.sites)
    try await snapshot(MainView(model: model), named: "main-sites-started")
    #expect(await model.start(two))
    #expect(valkey.startedFor == [one.name, two.name])
    #expect(try await !pageOfTwo().contains("is stopped"))
    await model.stop(one)
    #expect(valkey.isRunning && web.isRunning)
    #expect(model.status(of: one).text == "Stopped")
    #expect(model.status(of: two).text == "Running")
    #expect(model.status(of: worker, in: one) == "Starts with the site")
    await model.stop(two)
    #expect(!valkey.isRunning && web.isRunning)
    #expect(model.status(of: two).text == "Stopped")
    #expect(await model.start(two))
    await valkey.toggle()
    #expect(model.status(of: two).text == "Stopped: Valkey 9 is not running")
    #expect(model.needs(of: two).map(\.id) == [valkey.id] && model.needs(of: one).isEmpty)
    model.selection = .site(two.name)
    try await snapshot(MainView(model: model), named: "main-site-needs-start")
    await model.stop(two)

    await valkey.toggle()
    await wait(for: "Running on port 16570", of: valkey)
    #expect(await model.start(one))
    #expect(valkey.startedFor.isEmpty)
    await model.stop(one)
    #expect(valkey.isRunning)
    await valkey.toggle()
    #expect(!valkey.isRunning)

    await model.removeUse(valkey.id, of: one)
    let without = try #require(self.model(model, siteNamed: "apptest-one"))
    #expect(model.uses(of: without).isEmpty && without.usesNot == [valkey.id])
    #expect(await model.start(without))
    #expect(!valkey.isRunning)
    await model.addUse("mysql-0.1", to: without)
    let missing = try #require(self.model(model, siteNamed: "apptest-one"))
    #expect(
      model.status(of: missing)
        == SiteStatus(level: .attention, text: "Uses MySQL 0.1, which is not installed"))
    #expect(model.offer(forUse: "mysql-0.1") == nil)
    #expect(
      model.troubles.filter { $0.shown != nil }
        == [
          Trouble(
            id: "site apptest-one", title: "apptest-one",
            text: "Uses MySQL 0.1, which is not installed", shown: .site("apptest-one"))
        ])
    #expect(
      model.byNeed(model.sites, asked: ["apptest-two": .now]).map(\.0.name)
        == ["apptest-one", "apptest-two"])
    try await snapshot(
      MainView(model: model), named: "main-site-uses-missing", width: 1000, height: 1500)
    await model.removeUse("mysql-0.1", of: missing)
    #expect(self.model(model, siteNamed: "apptest-one")?.uses == nil)
    await model.addUse(valkey.id, to: without)
    #expect(self.model(model, siteNamed: "apptest-one")?.usesNot == nil)

    await model.stopAll()
    let folder = folders[0].path
    func ask(_ words: String...) async -> ControlReply {
      await model.answer(ControlRequest(arguments: words, folder: folder, isAgent: false))
    }
    let started = await ask("start", "apptest-one")
    #expect(started.status == 0)
    #expect(started.text == "apptest-one.local: Running\nValkey 9: Running on port 16570")
    #expect(await ask("status").text.contains("\tRunning"))
    let stopped = await ask("stop", "apptest-one.local")
    #expect(stopped.status == 0 && stopped.text.hasPrefix("apptest-one.local: Stopped"))
    #expect(!valkey.isRunning)
    #expect(await ask("start", "nothing").status == 1)
    #expect(await ask("site", "uses", "apptest-two").text.hasPrefix("\(valkey.id)\tStopped\t"))
    #expect(await ask("site", "uses", "apptest-two", "remove", valkey.id).text.hasPrefix("Nothing"))
    #expect(await ask("site", "uses", "apptest-two", "remove", valkey.id).status == 64)
    #expect(await ask("site", "uses", "apptest-two", "add", valkey.id).text.contains(valkey.id))
    #expect(await ask("site", "at-open", "apptest-two", "on").status == 0)
    #expect(self.model(model, siteNamed: "apptest-two")?.startsAtOpen == true)
    #expect(await ask("site", "at-open", "apptest-two.local", "off").status == 0)
    #expect(self.model(model, siteNamed: "apptest-two")?.startsAtOpen == false)
    #expect(await ask("site", "at-open", "apptest-two").text == "off")
    #expect(await ask("site", "at-open", "apptest-two", "maybe").status == 64)
  }

  @Test(.enabled(if: !ServiceKind.mysql.installed(in: Locations(root: dataRoot)).isEmpty))
  func aDatabaseIsCreatedAndLoadedFromTheServicePage() async throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appending(path: "a d \(UUID().uuidString.prefix(8))")
    try files.createDirectory(at: root, withIntermediateDirectories: true)
    try files.createSymbolicLink(
      at: root.appending(path: "programs"),
      withDestinationURL: Self.dataRoot.appending(path: "programs"))
    let suite = "app-tests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    for (key, port) in [
      ("mysqlPort", 16320), ("httpdPort", 16495), ("httpsPort", 16496), ("phpPort", 16650),
      ("postgresqlPort", 16322), ("mariadbPort", 16323), ("nginxPort", 16514),
    ] {
      defaults.set(port, forKey: key)
    }
    defer {
      defaults.removePersistentDomain(forName: suite)
      try? files.removeItem(at: root)
    }
    let model = AppModel(defaults: defaults, dataRoot: root)
    let mysql = try #require(model.services.first { $0.id == "mysql-8.4" })
    model.selection = .service(mysql.id)
    await mysql.createDatabase("apptest_shop")
    #expect(mysql.databaseFailure == "MySQL 8.4 is not running.")
    await mysql.toggle()
    for _ in 0..<300 where mysql.status != "Running on port 16320" {
      try? await Task.sleep(for: .milliseconds(100))
    }
    #expect(mysql.status == "Running on port 16320")
    await mysql.createDatabase("not valid")
    #expect(mysql.databaseFailure != nil)
    await mysql.createDatabase("apptest_shop")
    #expect(mysql.databaseFailure == nil)
    #expect(mysql.databases == ["apptest_shop"])
    let dump = root.appending(path: "dump.sql")
    try Data("CREATE TABLE items (name varchar(40));".utf8).write(to: dump)
    await mysql.loadDump(dump, into: "apptest_shop")
    #expect(mysql.databaseFailure == nil)
    await mysql.addUser("apptest_user", password: "secret", for: "apptest_shop")
    #expect(mysql.databaseFailure == nil)
    let saved = root.appending(path: "saved.sql.gz")
    await mysql.saveDump(of: "apptest_shop", to: saved)
    #expect(mysql.databaseFailure == nil)
    #expect(files.fileExists(atPath: saved.path))
    let first = try #require(await mysql.backUp("apptest_shop"))
    #expect(first.path.contains("/backups/mysql-8.4/apptest_shop/"))
    try Data("CREATE TABLE later (id int);".utf8).write(to: dump)
    await mysql.loadDump(dump, into: "apptest_shop")
    let kept = try #require(mysql.backups["apptest_shop"]?.first)
    await mysql.restore(kept, into: "apptest_shop")
    #expect(mysql.databaseFailure == nil)
    #expect(mysql.backups["apptest_shop"]?.count == 2)
    await mysql.loadDump(dump, into: "apptest_shop")
    #expect(mysql.databaseFailure == nil)
    await model.backUpDaily()
    await model.backUpDaily()
    let daily = (mysql.backups["apptest_shop"] ?? []).filter {
      $0.file.lastPathComponent.hasSuffix("-daily.sql.gz")
    }
    #expect(daily.count == 1 && mysql.backups["apptest_shop"]?.count == 3)
    var told: [Notice] = []
    AppModel.tells = { told.append($0) }
    defer { AppModel.tells = nil }
    let (place, tomorrow) = (mysql.backupsFolder, Date.now + 86_400)
    mysql.backupsFolder = { _ in URL(filePath: "/dev/null/backups") }
    await model.backUpDaily(on: tomorrow)
    await model.backUpDaily(on: tomorrow)
    #expect(told.map(\.title) == ["The daily backup of \(mysql.title) failed"])
    #expect(told.first?.body.hasSuffix(" \(appName) tries again within the hour.") == true)
    #expect(told.first?.service == mysql.id && told.first?.canStartAgain == false)
    mysql.backupsFolder = place
    await model.backUpDaily(on: tomorrow)
    await model.backUpDaily(on: tomorrow)
    #expect(mysql.databaseFailure == nil && told.count == 1)
    #expect(
      (mysql.backups["apptest_shop"] ?? []).filter {
        $0.file.lastPathComponent.hasSuffix("-daily.sql.gz")
      }.count == 2)
    let storage = await model.storage(of: mysql)
    #expect(storage.dataBytes > 0 && storage.backupBytes > 0)
    #expect(storage.lastBackup == mysql.backups["apptest_shop"]?.first?.date)
    try await snapshot(
      BackupsSheet(service: mysql, database: "apptest_shop"), named: "backups", width: 520,
      height: 420)
    let listed = try #require(mysql.backups["apptest_shop"])
    let oldest = try #require(listed.last)
    model.movesToTrash = { _ in throw CocoaError(.fileWriteNoPermission) }
    mysql.moveToTrash(oldest, of: "apptest_shop")
    #expect(mysql.databaseFailure != nil && mysql.backups["apptest_shop"] == listed)
    var trashed: [URL] = []
    model.movesToTrash = { file in
      trashed.append(file)
      try files.removeItem(at: file)
    }
    mysql.moveToTrash(oldest, of: "apptest_shop")
    #expect(trashed == [oldest.file] && mysql.databaseFailure == nil)
    #expect(mysql.backups["apptest_shop"] == Array(listed.dropLast()))
    for (tab, name) in [
      (SettingsTab.network, "network"), (.storage, "storage"), (.general, "general-all"),
      (.about, "about"),
    ] {
      model.settingsTab = tab
      try await snapshot(
        SettingsView(model: model), named: "settings-\(name)", width: 620, height: 640)
    }
    model.noticePermission = .notAsked
    try await snapshot(
      GeneralSettings(model: model), named: "settings-general-whole", width: 620, height: 1400)
    model.noticePermission = nil
    if model.webService != nil {
      let folder = root.appending(path: "linked site")
      try files.createDirectory(at: folder, withIntermediateDirectories: true)
      try Data("linked".utf8).write(to: folder.appending(path: "index.html"))
      #expect(
        await model.addSite(Site(name: "apptest-linked", folder: folder), newDatabaseOn: mysql))
      let linked = try #require(model.sites.first { $0.name == "apptest-linked" })
      #expect(linked.database == SiteDatabase(server: "mysql-8.4", name: "apptest_linked"))
      #expect(mysql.databases.contains("apptest_linked"))
      let lines = model.connectionLines(for: linked)
      #expect(lines.contains("DB_DATABASE=apptest_linked") && lines.contains("DB_PORT=16320"))
      #expect(lines.contains("DATABASE_URL=mysql://root@127.0.0.1:16320/apptest_linked"))
      try await snapshot(
        MainView(model: model), named: "main-site-database", width: 1000, height: 1300)
      try Data("DB_DATABASE=apptest_named\nDB_PORT=16320\n".utf8)
        .write(to: folder.appending(path: ".env"))
      let named = try #require(model.databaseInEnv(of: linked))
      #expect(named.server?.id == mysql.id, "\(named.text)")
      #expect(named.link == nil)
      try await snapshot(
        MainView(model: model), named: "main-site-database-named", width: 1000, height: 1300)
      await model.makeDatabase(named.name, on: mysql, for: linked)
      #expect(mysql.databases.contains("apptest_named"))
      #expect(
        model.sites.first { $0.name == "apptest-linked" }?.database
          == SiteDatabase(server: "mysql-8.4", name: "apptest_named"))
      await model.removeSite(linked)
      model.selection = .service(mysql.id)
    }
    if model.toolPrograms["adminer"] != nil, model.webService != nil, !model.phpLines.isEmpty {
      let link = try #require(await model.adminerLink(for: mysql, database: "apptest_shop"))
      #expect(link.absoluteString == "https://adminer.local:16496/\(mysql.id)?db=apptest_shop")
      var page = ""
      for _ in 0..<50 where !page.contains("select=items") {
        let jar = root.appending(path: "cookies").path
        page =
          (try? await curl([
            "--location", "-c", jar, "-b", jar, "--cacert",
            root.appending(path: "certs/authority.pem").path, "--resolve",
            "adminer.local:16496:127.0.0.1", link.absoluteString,
          ])) ?? ""
        if !page.contains("select=items") { try? await Task.sleep(for: .milliseconds(200)) }
      }
      #expect(page.contains("select=items"))
      let bare = try? await curl([
        "--location", "-c", root.appending(path: "bare cookies").path, "--cacert",
        root.appending(path: "certs/authority.pem").path, "--resolve",
        "adminer.local:16496:127.0.0.1", "https://adminer.local:16496/",
      ])
      #expect(bare?.contains(">apptest_shop<") == true)
      #expect(model.sites.isEmpty)
      #expect(!(await model.addSite(Site(name: "adminer", folder: root))))
      await model.setNames(["Not A Name"], of: .adminer)
      #expect(model.toolFailure != nil && model.toolNames["adminer"] == [])
      await model.setNames(["apptest-db.local"], of: .adminer)
      #expect(model.toolFailure == nil)
      let otherName = try? await curl([
        "--output", "/dev/null", "--write-out", "%{http_code}", "--cacert",
        root.appending(path: "certs/authority.pem").path, "--resolve",
        "apptest-db.local:16496:127.0.0.1", "https://apptest-db.local:16496/",
      ])
      #expect(otherName == "302")
      model.selection = .tool("adminer")
      try? await snapshot(MainView(model: model), named: "main-adminer")
      if model.toolPrograms["phpmyadmin"] != nil {
        #expect(model.databaseTool(for: mysql) == "Adminer")
        model.opensInPHPMyAdmin = true
        #expect(model.databaseTool(for: mysql) == "phpMyAdmin")
        let link = try #require(await model.databaseLink(for: mysql, database: "apptest_shop"))
        let listed = model.services.filter { $0.kind == .mysql || $0.kind == .mariadb }
        let number = try #require(listed.firstIndex { $0 === mysql }) + 1
        #expect(
          link.absoluteString
            == "https://phpmyadmin.local:16496/index.php?route=/database/structure"
            + "&server=\(number)&db=apptest_shop")
        let tables = try? await curl([
          "--location", "--max-time", "30", "--cacert",
          root.appending(path: "certs/authority.pem").path, "--resolve",
          "phpmyadmin.local:16496:127.0.0.1", link.absoluteString,
        ])
        #expect(tables?.contains("items") == true && tables?.contains("pma_username") == false)
        #expect(await model.phpMyAdminLink()?.query() == "route=/&server=\(number)")
        model.selection = .tool("phpmyadmin")
        try? await snapshot(MainView(model: model), named: "main-phpmyadmin")
        model.opensInPHPMyAdmin = false
      }
      model.selection = .service(mysql.id)
    }
    try? await snapshot(MainView(model: model), named: "main-database", height: 1500)
    let option = try #require(mysql.kind.options.first)
    #expect(model.choice(of: option, for: mysql) == 0)
    await model.setChoice(2, of: option, for: mysql)
    let mysqlAgain = try #require(model.services.first { $0.id == "mysql-8.4" })
    #expect(model.choice(of: option, for: mysqlAgain) == 2)
    for _ in 0..<300 where mysqlAgain.status != "Running on port 16320" {
      try? await Task.sleep(for: .milliseconds(100))
    }
    #expect(mysqlAgain.status == "Running on port 16320")
    try await snapshot(
      MainView(model: model), named: "main-mysql-settings", width: 1000, height: 1000)
    model.agentHome = root.appending(path: "home")
    var removed = Site(name: "apptest-gone", folder: root.appending(path: "gone"))
    removed.database = SiteDatabase(server: mysqlAgain.id, name: "apptest_shop")
    model.record(removed: removed)
    await model.measure()
    let gone = try #require(model.removedSites.first)
    #expect(gone.hasDatabase && gone.bytes == nil)
    #expect(model.warning(trashing: gone).hasSuffix("The database apptest_shop is not touched."))
    let asked = model.warning(deleting: gone)
    #expect(asked.contains("apptest_shop on \(mysqlAgain.title) is deleted with all its tables"))
    #expect(asked.contains("if the backup fails, nothing is deleted"))
    await model.deleteDatabase(of: gone)
    #expect(model.maintenanceFailure == nil && !mysqlAgain.databases.contains("apptest_shop"))
    #expect(model.removedSites.first?.hasDatabase == false)
    #expect(
      mysqlAgain.backups["apptest_shop"]?.first?.file.lastPathComponent
        .hasSuffix("-before-delete.sql.gz") == true)
    await model.stopAll()
    #expect(mysqlAgain.status == "Stopped")
  }

  @Test(.enabled(if: !ServiceKind.mailpit.installed(in: Locations(root: dataRoot)).isEmpty))
  func mailASiteSendsIsCaughtAndCountedOnTheMailpitPage() async throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appending(path: "a m \(UUID().uuidString.prefix(8))")
    try files.createDirectory(at: root, withIntermediateDirectories: true)
    try files.createSymbolicLink(
      at: root.appending(path: "programs"),
      withDestinationURL: Self.dataRoot.appending(path: "programs"))
    let suite = "app-tests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    for (key, port) in [
      ("mailpitPort", 16460), ("httpdPort", 16497), ("httpsPort", 16498), ("phpPort", 16700),
    ] {
      defaults.set(port, forKey: key)
    }
    defer {
      defaults.removePersistentDomain(forName: suite)
      try? files.removeItem(at: root)
    }
    let model = AppModel(defaults: defaults, dataRoot: root)
    let mailpit = try #require(model.services.first { $0.kind == .mailpit })
    #expect(mailpit.title == "Mailpit 1")
    #expect(model.phpOptions.mailCommand?.hasSuffix("sendmail -S 127.0.0.1:16460 -t -i") == true)
    model.selection = .service(mailpit.id)
    #expect(await model.caughtMail(of: mailpit) == nil)
    let page = try #require(await model.page(of: mailpit))
    let hasWeb = model.webService != nil
    #expect(
      page.absoluteString == (hasWeb ? "https://mailpit.local:16498" : "http://127.0.0.1:23460"))
    do {
      await wait(for: "Running on port 16460", of: mailpit)
      #expect(mailpit.status == "Running on port 16460")
      let mail = root.appending(path: "mail.txt")
      try "From: a@example.test\r\nTo: b@example.test\r\nSubject: app check\r\n\r\nhello\r\n"
        .write(to: mail, atomically: true, encoding: .utf8)
      for _ in 0..<50 where (try? await curl(["http://127.0.0.1:23460/readyz"])) == nil {
        try? await Task.sleep(for: .milliseconds(100))
      }
      _ = try await curl([
        "--url", "smtp://127.0.0.1:16460", "--mail-from", "a@example.test", "--mail-rcpt",
        "b@example.test", "--upload-file", mail.path,
      ])
      if hasWeb {
        let listed = try await curl([
          "--cacert", root.appending(path: "certs/authority.pem").path, "--resolve",
          "mailpit.local:16498:127.0.0.1", "https://mailpit.local:16498/api/v1/messages",
        ])
        #expect(listed.contains("\"Subject\":\"app check\""))
        #expect(!(await model.addSite(Site(name: "mailpit", folder: root))))
      }
      #expect(await model.caughtMail(of: mailpit) == "1 caught, 1 new")
      #expect(model.sites.isEmpty)
      try? await snapshot(MainView(model: model), named: "main-mailpit", settle: .seconds(1))
      let moved = try #require(await model.setPort(16461, of: mailpit))
      #expect(model.tool(of: moved)?.proxy == 23461)
      #expect(model.phpOptions.mailCommand?.hasSuffix("sendmail -S 127.0.0.1:16461 -t -i") == true)
      await wait(for: "Running on port 16461", of: moved)
      #expect(moved.status == "Running on port 16461")
    } catch {
      Issue.record(error)
    }
    await model.stopAll()
    #expect(model.running.isEmpty)
  }

  @Test(
    .enabled(
      if: [ServiceKind.pgweb, .postgresql].allSatisfy {
        !$0.installed(in: Locations(root: dataRoot)).isEmpty
      }))
  func aPostgreSQLDatabaseOpensInPgwebAlreadyConnected() async throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appending(path: "a p \(UUID().uuidString.prefix(8))")
    try files.createDirectory(at: root, withIntermediateDirectories: true)
    try files.createSymbolicLink(
      at: root.appending(path: "programs"),
      withDestinationURL: Self.dataRoot.appending(path: "programs"))
    let suite = "app-tests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    for (key, port) in [
      ("postgresqlPort", 16321), ("pgwebPort", 16462), ("httpdPort", 16499), ("httpsPort", 16500),
      ("phpPort", 16750),
    ] {
      defaults.set(port, forKey: key)
    }
    defer {
      defaults.removePersistentDomain(forName: suite)
      try? files.removeItem(at: root)
    }
    let model = AppModel(defaults: defaults, dataRoot: root)
    let postgres = try #require(model.services.first { $0.kind == .postgresql })
    let pgweb = try #require(model.services.first { $0.kind == .pgweb })
    #expect(pgweb.title == "pgweb 0.17")
    #expect(model.databaseTool(for: postgres) == "pgweb")
    if let mysql = model.services.first(where: { $0.kind == .mysql }) {
      let expected = [("adminer", "Adminer"), ("phpmyadmin", "phpMyAdmin")]
        .first { model.toolPrograms[$0.0] != nil }?.1
      #expect(model.databaseTool(for: mysql) == expected)
    }
    do {
      await postgres.toggle()
      for _ in 0..<300 where postgres.status != "Running on port 16321" {
        try? await Task.sleep(for: .milliseconds(100))
      }
      #expect(postgres.status == "Running on port 16321")
      await postgres.createDatabase("apptest_pg")
      #expect(postgres.databaseFailure == nil)
      let link = try #require(await model.databaseLink(for: postgres, database: "apptest_pg"))
      let hasWeb = model.webService != nil
      let page = hasWeb ? "https://pgweb.local:16500" : "http://127.0.0.1:16462"
      #expect(link.absoluteString.hasPrefix("\(page)/?session="))
      #expect(pgweb.status == "Running on port 16462")
      let session = try #require(URLComponents(url: link, resolvingAgainstBaseURL: false))
        .queryItems?.first?.value
      let connection = try await curl(
        (hasWeb
          ? [
            "--cacert", root.appending(path: "certs/authority.pem").path, "--resolve",
            "pgweb.local:16500:127.0.0.1",
          ] : []) + ["--header", "x-session-id: \(session ?? "")", "\(page)/api/connection"])
      #expect(connection.contains("apptest_pg"))
      #expect(model.sites.isEmpty)
      model.selection = .service(postgres.id)
      try? await snapshot(MainView(model: model), named: "main-postgresql")
      model.selection = .service(pgweb.id)
      try? await snapshot(MainView(model: model), named: "main-pgweb")
      await postgres.toggle()
      #expect(await model.databaseLink(for: postgres, database: "apptest_pg") == nil)
    } catch {
      Issue.record(error)
    }
    await model.stopAll()
    #expect(pgweb.status == "Stopped")
  }

  @Test(
    .enabled(
      if: [ServiceKind.meilisearch, .typesense, .mongodb, .rustfs, .go].allSatisfy {
        !$0.installed(in: Locations(root: dataRoot)).isEmpty
      }))
  func theStoresRunFromTheirPagesAndTheOtherLanguagesAreListed() async throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appending(path: "a s \(UUID().uuidString.prefix(8))")
    try files.createDirectory(at: root, withIntermediateDirectories: true)
    try files.createSymbolicLink(
      at: root.appending(path: "programs"),
      withDestinationURL: Self.dataRoot.appending(path: "programs"))
    let suite = "app-tests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    let stores = [
      (ServiceKind.meilisearch, 16731), (.typesense, 16733), (.mongodb, 16735), (.rustfs, 16737),
    ]
    try files.createDirectory(
      at: root.appending(path: "services/meilisearch-1.60/data"),
      withIntermediateDirectories: true)
    for (key, port) in stores.map({ ("\($0.0.id)Port", $0.1) }) + [
      ("meilisearchPort", 16729), ("meilisearch-1_60Port", 16731), ("valkeyPort", 16388),
      ("redisPort", 16389), ("memcachedPort", 16313),
      ("httpdPort", 16501), ("httpsPort", 16502), ("phpPort", 16850),
    ] {
      defaults.set(port, forKey: key)
    }
    defer {
      defaults.removePersistentDomain(forName: suite)
      try? files.removeItem(at: root)
    }
    let model = AppModel(defaults: defaults, dataRoot: root)
    for (kind, port) in stores {
      let service = try #require(model.services.first { $0.kind == kind })
      await service.toggle()
      for _ in 0..<300 where service.status != "Running on port \(port)" {
        try? await Task.sleep(for: .milliseconds(100))
      }
      #expect(service.status == "Running on port \(port)", "\(kind.name)")
      #expect((service.database != nil) == (kind == .mongodb))
    }
    let meilisearch = try #require(model.services.first { $0.kind == .meilisearch })
    #expect(meilisearch.id == "meilisearch-1" && meilisearch.title == "Meilisearch 1")
    #expect(files.fileExists(atPath: root.appending(path: "services/meilisearch-1/data").path))
    #expect(!files.fileExists(atPath: root.appending(path: "services/meilisearch-1.60").path))

    let mongo = try #require(model.services.first { $0.kind == .mongodb })
    let shell = mongo.program.directory.appending(path: "bin/mongosh")
    let items = "db.getSiblingDB('shop').items"
    let ask = { (script: String) in
      try await self.run(
        URL(filePath: "/usr/bin/env"),
        [
          "HOME=\(root.path)", shell.path, "--quiet", "--norc", "mongodb://127.0.0.1:16735",
          "--eval", script,
        ])
    }
    _ = try await ask("\(items).insertOne({name: 'lamp'})")
    await mongo.refreshDatabases()
    #expect(mongo.databases == ["shop"] && mongo.databaseFailure == nil)
    #expect(!model.databaseServers.contains { $0 === mongo })
    #expect(model.backedUpServers.contains { $0 === mongo })
    #expect(model.databaseTool(for: mongo) == nil)
    let saved = try #require(await mongo.backUp("shop"))
    #expect(saved.lastPathComponent.hasSuffix(".archive.gz"))
    _ = try await ask("\(items).insertOne({name: 'desk'})")
    await mongo.restore(try #require(mongo.backups["shop"]?.first), into: "shop")
    #expect(mongo.databaseFailure == nil && mongo.backups["shop"]?.count == 2)
    #expect(
      try await ask("print(\(items).find().toArray().map(found => found.name).join())")
        .trimmingCharacters(in: .whitespacesAndNewlines) == "lamp")
    await model.backUpDaily()
    let names = mongo.backups["shop"]?.map(\.file.lastPathComponent) ?? []
    #expect(names.contains { $0.hasSuffix("-daily.archive.gz") })
    model.selection = .service(mongo.id)
    try? await snapshot(MainView(model: model), named: "main-mongodb", height: 1100)
    model.selection = .service(meilisearch.id)
    try? await snapshot(MainView(model: model), named: "main-meilisearch", height: 1100)
    for section in [SidebarSection.languages, .tools] {
      model.selection = .section(section)
      try? await snapshot(
        MainView(model: model), named: "main-section-\(section.rawValue)", height: 1300)
    }
    #expect(try await curl(["http://127.0.0.1:16731/health"]).contains("available"))
    let key = ["--header", "X-TYPESENSE-API-KEY: xyz", "http://127.0.0.1:16733/collections"]
    #expect(try await curl(key) == "[]")
    #expect(model.offers(for: .service).allSatisfy { $0.kind.category != .store })
    let installed = Locations(root: root)
    for runtime in ServiceKind.runtimes where !runtime.kind.installed(in: installed).isEmpty {
      #expect(model.languageRows.contains { $0.kind == runtime.kind }, "\(runtime.kind.name)")
    }
    if model.toolPrograms["phpcacheadmin"] != nil, !model.phpLines.isEmpty {
      let tool = try #require(model.webTool(.phpCacheAdmin))
      #expect(tool.environment?["PCA_REDIS_0_PORT"] == "16388")
      #expect(tool.environment?["PCA_MEMCACHED_0_PORT"] == "16313")
    }
    let typesense = try #require(model.services.first { $0.kind == .typesense })
    model.selection = .service(typesense.id)
    try? await snapshot(MainView(model: model), named: "main-typesense", height: 1100)
    let rustfs = try #require(model.services.first { $0.kind == .rustfs })
    model.selection = .service(rustfs.id)
    try? await snapshot(MainView(model: model), named: "main-rustfs")
    let go = try #require(model.languageRows.first { $0.kind == .go })
    model.selection = .language(go.id)
    try? await snapshot(MainView(model: model), named: "main-go", height: 1100)
    for kind in [ServiceKind.python, .ruby, .elixir] {
      guard let row = model.languageRows.first(where: { $0.kind == kind }) else { continue }
      model.selection = .language(row.id)
      try? await snapshot(MainView(model: model), named: "main-\(kind.id)", height: 1100)
    }
    await model.stopAll()
    for (kind, _) in stores {
      #expect(model.services.first { $0.kind == kind }?.status == "Stopped", "\(kind.name)")
    }
  }

  struct CurlFailure: Error, CustomStringConvertible {
    let description: String
  }

  func model(_ model: AppModel, siteNamed name: String) -> Site? {
    model.sites.first { $0.name == name }
  }

  nonisolated func curl(_ arguments: [String]) async throws -> String {
    try await run(
      URL(filePath: "/usr/bin/curl"),
      ["--silent", "--show-error", "--fail", "--max-time", "5"] + arguments)
  }

  nonisolated func run(_ program: URL, _ arguments: [String]) async throws -> String {
    try await Task.detached {
      let process = Process()
      let output = Pipe()
      let problems = Pipe()
      process.executableURL = program
      process.arguments = arguments
      process.standardOutput = output
      process.standardError = problems
      try process.run()
      let data = output.fileHandleForReading.readDataToEndOfFile()
      let said = problems.fileHandleForReading.readDataToEndOfFile()
      process.waitUntilExit()
      guard process.terminationStatus == 0 else {
        throw CurlFailure(description: String(decoding: said, as: UTF8.self))
      }
      return String(decoding: data, as: UTF8.self)
    }.value
  }

  @Test func reopeningForALanguageQuitsWithoutTheQuestion() {
    let model = AppModel(
      defaults: UserDefaults(suiteName: UUID().uuidString)!, dataRoot: Self.dataRoot)
    var reopened = false
    model.reopens = { reopened = true }
    model.reopen()
    #expect(reopened && model.quitsByCommand)
    #expect(AppModel.languages.map(\.code) == ["en", "ar", "bn", "zh-Hans", "tr", "id"])
  }

  @Test func theSkillForAgentsIsWrittenInEveryLanguageWithTheVersionAndEveryCommand() throws {
    let model = AppModel(
      defaults: UserDefaults(suiteName: UUID().uuidString)!, dataRoot: Self.dataRoot)
    let command = appName.lowercased()
    let codes = AppModel.languages.map(\.code)
    #expect(
      try FileManager.default.contentsOfDirectory(atPath: model.skillsFolder.path).sorted()
        == codes.map { "\(command)-\($0.lowercased())-v\(appVersion.replacing(".", with: "-"))" }
        .sorted())
    let spans = { (line: Substring) in line.matches(of: /`[^`]*`/).map { String($0.0) }.sorted() }
    let english = model.skill(in: "en").split(separator: "\n", omittingEmptySubsequences: false)
    #expect(english.contains("# \(appName) \(appVersion)"))
    #expect(model.skill(in: "en").contains("\"\(model.launcherFolder.path)/\(command)\""))
    for code in codes {
      let folder = model.skillFolder(in: code)
      let skill = try String(contentsOf: folder.appending(path: "SKILL.md"), encoding: .utf8)
      let lines = skill.split(separator: "\n", omittingEmptySubsequences: false)
      #expect(lines[1] == "name: \(folder.lastPathComponent)", "\(code)")
      #expect(lines.contains("  version: \"\(appVersion)\""), "\(code)")
      #expect(lines.contains("  language: \"\(code)\""), "\(code)")
      #expect(lines[2].hasPrefix("description: ") && lines[2].count < 1024, "\(code)")
      #expect(!lines[2].dropFirst(13).contains(": "), "\(code)")
      #expect(code == "en" || lines[2] != english[2], "\(code) is not translated")
      #expect(!skill.contains(/\{[a-z]+\}/), "\(code)")
      for (words, meaning) in AppModel.usage {
        #expect(lines.contains(Substring(AgentSkill.line(command, words, meaning))), "\(words)")
      }
      #expect(lines.count == english.count, "\(code)")
      for (one, other) in zip(english, lines) {
        let same = spans(other).map { $0 == "`\(code)`" ? "`en`" : $0 }.sorted()
        #expect(spans(one) == same, "\(code): \(other)")
      }
    }
  }

  @Test func aboutCarriesTheLegalLinesAndTheLicences() async throws {
    let credits = Legal.credits
    for words in [
      "NO WARRANTY", "General Public License, version 3 only", appName, Legal.source, "Redis Ltd",
    ] {
      #expect(credits.string.contains(words))
    }
    #expect(!credits.string.contains("{") && !Legal.source.isEmpty)
    for name in ["COPYING", "SparkleLicence"] {
      let file = try #require(Bundle.main.url(forResource: name, withExtension: "txt"))
      #expect(try String(contentsOf: file, encoding: .utf8).count > 5000)
    }
    #expect(Updates.controller == nil)
    try await snapshot(
      Text(AttributedString(credits)).padding().frame(width: 420), named: "credits", width: 420,
      height: 900, appearance: .darkAqua)
  }

  func snapshot(
    _ view: some View, named name: String, width: CGFloat = 900, height: CGFloat = 560,
    settle: Duration = .milliseconds(500), appearance: NSAppearance.Name = .aqua
  ) async throws {
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: width, height: height),
      styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered,
      defer: false)
    let host = NSHostingView(rootView: view)
    host.sceneBridgingOptions = [.title, .toolbars]
    window.appearance = NSAppearance(named: appearance)
    window.contentView = host
    window.layoutIfNeeded()
    try await Task.sleep(for: settle)
    let frame = try #require(window.contentView?.superview)
    let image = try #require(frame.bitmapImageRepForCachingDisplay(in: frame.bounds))
    frame.cacheDisplay(in: frame.bounds, to: image)
    let folder = Self.repo.appending(path: ".work/build/snapshots")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try #require(image.representation(using: .png, properties: [:]))
      .write(to: folder.appending(path: "\(name).png"))
  }
}
