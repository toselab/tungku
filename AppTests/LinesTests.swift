import Core
import Foundation
import Testing

@testable import App

@MainActor @Suite(.serialized) struct LinesTests {
  nonisolated static let installed = CombinationTests.installed

  func withModel(
    _ programs: [String: String], ports: [String: Int], also settings: [String: Any] = [:],
    _ body: @MainActor (AppModel, URL, UserDefaults) async throws -> Void
  ) async throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appending(path: "l t \(UUID().uuidString.prefix(8))")
    let folder = root.appending(path: "programs")
    try files.createDirectory(at: folder, withIntermediateDirectories: true)
    let suite = "lines-tests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer {
      defaults.removePersistentDomain(forName: suite)
      try? files.removeItem(at: root)
    }
    for (name, of) in programs {
      let words = of.split(separator: " ").map(String.init)
      let program = try #require(
        Self.installed.allInstalled(words[0]).first { $0.version == words.last }
          ?? Self.installed.installed(words[0]), "\(of)")
      try files.createSymbolicLink(
        at: folder.appending(path: name), withDestinationURL: program.directory)
    }
    for (key, port) in ports { defaults.set(port, forKey: key) }
    for (key, value) in settings { defaults.set(value, forKey: key) }
    let model = AppModel(
      defaults: defaults, dataRoot: root, catalogFolder: CombinationTests.catalogFolder)
    try #require(model.services.allSatisfy { (16200...16299).contains($0.port) })
    do { try await body(model, root, defaults) } catch { Issue.record(error) }
    await model.stopAll()
    for _ in 0..<50 where (16200...16299).contains(where: somethingListens) {
      try? await Task.sleep(for: .milliseconds(100))
    }
    #expect((16200...16299).filter(somethingListens) == [])
  }

  func running(_ service: ServiceModel?) async -> Bool {
    for _ in 0..<600 where service?.status == "Starting…" {
      try? await Task.sleep(for: .milliseconds(100))
    }
    return service?.status.hasPrefix("Running on port") == true
  }

  @Test(.enabled(if: CombinationTests.has(.apache, .nginx, .memcached, .uv, .rust)))
  func aProgramWithOneLineIsUpdatedAcrossItsNumbersAndKeepsItsSettings() async throws {
    try await withModel(
      [
        "httpd-2.4.1": "httpd", "nginx-1.29.0": "nginx", "memcached-1.5.9": "memcached",
        "uv-0.13.15": "uv", "rust-1.100.1": "rust",
      ],
      ports: [
        "httpdPort": 16200, "httpsPort": 16201, "nginx-1_29Port": 16202,
        "memcached-1_5Port": 16203, "phpPort": 16100,
      ], also: ["memcached-1_5StartsAtOpen": true, "memcached-1_5_memory": 1]
    ) { model, root, defaults in
      let folder = root.appending(path: "shop")
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      try Data("it works".utf8).write(to: folder.appending(path: "index.html"))
      var site = Site(name: "lines-shop", folder: folder)
      (site.server, site.uses) = ("nginx", ["memcached-1.5"])
      #expect(await model.addSite(site))
      let ofOneLine = [ServiceKind.memcached, .nginx, .uv, .rust]
      #expect(!model.offers.contains { ofOneLine.contains($0.kind) })
      #expect(model.languageRows.filter { $0.kind == .rust }.count == 1)
      let updates = model.availableUpdates
      for name in ["Memcached 1.6", "nginx 1.30", "uv 0.14", "Rust 1.101"] {
        #expect(updates.contains { $0.hasPrefix(name) }, "\(name) in \(updates)")
      }

      let memcached = try #require(model.services.first { $0.kind == .memcached })
      if !memcached.isRunning { await memcached.toggle() }
      #expect(await running(memcached) && memcached.port == 16203)
      model.selection = .service(memcached.id)
      #expect(await model.installUpdates(of: "memcached").count == 1)
      let updated = model.services.filter { $0.kind == .memcached }
      #expect(updated.map(\.id) == ["memcached-1.6"] && updated.first?.port == 16203)
      #expect(await running(updated.first))
      #expect(model.selectedService === updated.first)
      #expect(defaults.bool(forKey: "memcached-1_6StartsAtOpen"))
      #expect(defaults.integer(forKey: "memcached-1_6_memory") == 1)
      #expect(Locations(root: root).allInstalled("memcached").count == 1)
      let used = try #require(model.sites.first { $0.name == site.name })
      #expect(used.uses == ["memcached-1.6"])
      #expect(model.uses(of: used).allSatisfy { $0.service != nil })

      #expect(await model.installUpdates(of: "nginx").count == 1)
      let nginx = model.services.filter { $0.kind == .nginx }
      #expect(nginx.map(\.id) == ["nginx-1.30"] && nginx.first?.port == 16202)
      #expect(Locations(root: root).allInstalled("nginx").count == 1)
      #expect(model.sites.first?.usesNginx == true && model.sites.first?.problem == nil)

      model.selection = .language("uv-0.13")
      #expect(await model.installUpdates(of: "uv").count == 1)
      #expect(model.selection == .language("uv-0.14"))
      #expect(model.languageRows.filter { $0.kind == .uv }.map(\.id) == ["uv-0.14"])
    }
  }

  @Test(.enabled(if: CombinationTests.has(.memcached)))
  func twoNumbersOfAProgramWithOneLineAreOneRowWhenTheAppOpens() async throws {
    try await withModel(
      ["memcached-1.5.9": "memcached", "memcached-1.6.0": "memcached"],
      ports: ["memcached-1_5Port": 16210]
    ) { model, root, _ in
      #expect(model.services.map(\.id) == ["memcached-1.6"])
      #expect(model.services.first?.port == 16210)
      await model.remove(.memcached, version: "1.6.0")
      #expect(Locations(root: root).allInstalled("memcached").isEmpty)
    }
  }

  func offers(_ model: AppModel, _ kind: ServiceKind, _ lines: String...) throws -> [ServiceOffer] {
    try lines.map { line in
      try #require(
        model.offers.first {
          $0.kind == kind && kind.line(ofVersion: $0.entry.version) == line
        }, "\(kind.id) \(line)")
    }
  }

  func ask(_ model: AppModel, _ words: String...) async -> ControlReply {
    await model.answer(ControlRequest(arguments: words, folder: "/"))
  }

  @Test(.enabled(if: FileManager.default.fileExists(atPath: CombinationTests.catalogFolder.path)))
  func aSecondLineOfAServerGetsAPortOfItsOwn() async throws {
    try await withModel([:], ports: ["postgresqlPort": 16220, "mariadbPort": 16221]) {
      model, _, defaults in
      await model.install(try offers(model, .postgresql, "19", "18"))
      #expect(model.installFailure == nil)
      let ports = Dictionary(uniqueKeysWithValues: model.services.map { ($0.id, $0.port) })
      #expect(ports == ["postgresql-19": 16220, "postgresql-18": 16222])
      #expect(defaults.integer(forKey: "postgresql-18Port") == 16222)
      await model.startAll()
      for service in model.services { #expect(await running(service), "\(service.status)") }
      let older = try #require(model.services.first { $0.id == "postgresql-18" })
      let shared = try #require(await model.setPort(16220, of: older))
      #expect(!shared.isRunning && shared.takenPort == 16220)
      #expect(model.holder(ofPort: 16220, wantedBy: shared)?.id == "postgresql-19")
      let said = await ask(model, "start", "postgresql-18")
      #expect(said.status == 1)
      #expect(said.text.contains("Port 16220 is held by PostgreSQL 19"), "\(said.text)")
      #expect(said.text.contains("stop postgresql-19"), "\(said.text)")
      model.selection = .service("postgresql-18")
      try await AppTests().snapshot(MainView(model: model), named: "main-port-of-own-server")

      await model.stopAll()
      let (newer, second) = try (
        #require(model.services.first { $0.id == "postgresql-19" }),
        #require(model.services.first { $0.id == "postgresql-18" })
      )
      #expect(model.sharer(ofPortOf: second) === newer && model.sharer(ofPortOf: newer) == nil)
      model.selection = .section(.services)
      try await AppTests().snapshot(MainView(model: model), named: "main-section-services-port")
      let free = model.freePort(for: second, insteadOf: 16220)
      await model.useFreePort(free, insteadOf: 16220, for: second)
      let freed = try #require(model.services.first { $0.id == "postgresql-18" })
      #expect(freed.port == 16222 && model.sharer(ofPortOf: freed) == nil)
      let program = try #require(
        model.programs(for: .service).first { $0.kind == .postgresql })
      #expect(program.installed.map { $0.prefix(2) } == ["19", "18"])
      #expect(program.offers.map(\.title) == ["PostgreSQL 17", "PostgreSQL 16"])
      try await AppTests().snapshot(
        AddServiceSheet(model: model, adding: .service), named: "add-service-installed",
        width: 520, height: 560)
    }
  }

  @Test(.enabled(if: FileManager.default.fileExists(atPath: CombinationTests.catalogFolder.path)))
  func everyMySQLLineRunsBesideTheOthers() async throws {
    try await withModel([:], ports: ["mysqlPort": 16230]) { model, _, _ in
      await model.install(try offers(model, .mysql, "8.4", "9.7", "8.0"))
      #expect(model.installFailure == nil)
      #expect(Set(model.services.map(\.port)) == [16230, 16231, 16232])
      #expect(model.services.first { $0.id == "mysql-8.4" }?.port == 16230)
      await model.startAll()
      for service in model.services { #expect(await running(service), "\(service.status)") }
    }
  }

  @Test(.enabled(if: CombinationTests.has(.node, .rust)))
  func installTakesTheNewestOrTheNamedLineAndSaysWhichThereAre() async throws {
    try await withModel(["node-26.15.0": "node", "rust-1.100.1": "rust"], ports: [:]) {
      model, root, defaults in
      let command = appName.lowercased()
      let newest = await ask(model, "install", "node")
      #expect(newest.status == 0 && newest.text.hasPrefix("Node.js 26.15.0 is installed already."))
      #expect(newest.text.contains("24, 22"), "\(newest.text)")
      #expect(newest.text.contains("\(command) update node"), "\(newest.text)")
      #expect(model.nodeVersions == ["26.15.0"])
      let rust = await ask(model, "install", "Rust")
      #expect(rust.status == 0 && rust.text.contains("Rust 1.100.1 is installed already."))

      let gone = await ask(model, "install", "node", "20")
      #expect(gone.status == 1, "\(gone.text)")
      #expect(gone.text == "Node.js 20 is not offered. Its lines: 26, 24, 22.")
      let all = await ask(model, "install")
      let rows = all.text.split(separator: "\n")
      for row in [
        "node 26\t26.15.1\tinstalled: 26.15.0", "node 24\t24.24.0", "postgresql 16\t16.16",
      ] {
        #expect(rows.contains { $0 == row }, "\(row) in \(all.text)")
      }
      let locations = Locations(root: root)
      let listed = CommandLineTool.list(in: locations, defaults: defaults).map(\.line)
      #expect(listed.contains("offered\tnode 24\t24.24.0"))
      #expect(
        !listed.contains { $0.hasPrefix("offered\tnode 26") || $0.hasPrefix("offered\trust ") })

      let older = await ask(model, "install", "node", "22")
      #expect(older.status == 0 && older.text.hasPrefix("Node.js 22"), "\(older.text)")
      #expect(model.nodeVersions.map { $0.prefix(2) } == ["26", "22"])
      #expect(await ask(model, "install", "node", "22").text.contains("is installed already"))
    }
  }

  @Test(
    .enabled(
      if: CombinationTests.has(.apache, .node, .php)
        && FileManager.default.fileExists(atPath: CombinationTests.catalogFolder.path)))
  func siteCheckNamesTheLanguagesAndVersionsAProjectAsksForThatAreNotInstalled() async throws {
    try await withModel(
      ["httpd-2.4.72": "httpd", "node-26.15.1": "node", "php-8.6.1": "php"],
      ports: ["httpdPort": 16200, "httpsPort": 16201, "phpPort": 16100]
    ) { model, root, _ in
      let name = appName.lowercased()
      func check(_ site: String, _ files: [String: String]) async throws -> [String] {
        let folder = root.appending(path: site)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (file, text) in files { try Data(text.utf8).write(to: folder.appending(path: file)) }
        #expect(await model.addSite(model.suggestion(for: folder), starting: false))
        return await ask(model, "site", "check", site).text.components(separatedBy: "\n")
      }
      let php = try await check(
        "lines-php",
        ["index.php": "<?php", "composer.json": #"{"require": {"php": ">=8.2 <8.4"}}"#])
      #expect(php.first?.hasSuffix(": \(name) install php 8.3") == true, "\(php)")
      let none = try await check(
        "lines-old", ["index.php": "<?php", "composer.json": #"{"require": {"php": "^5.6"}}"#])
      #expect(none.first?.contains("^5.6") == true, "\(none)")
      #expect(none.first?.contains(": \(name)") == false, "\(none)")
      let package = #"{"engines": {"node": "^22.1"}, "scripts": {"dev": "x"}}"#
      let node = try await check(
        "lines-node", ["package.json": package, "vite.config.js": "", "pnpm-lock.yaml": ""])
      #expect(node.first == "pnpm is not installed: \(name) install pnpm", "\(node)")
      #expect(node.contains { $0.hasSuffix(": \(name) install node 22") }, "\(node)")
      let python = try await check("lines-python", ["manage.py": "", "requirements.txt": ""])
      #expect(python.first == "Python is not installed: \(name) install python", "\(python)")

      let dev = try await check(
        "lines-dev",
        [
          "index.php": "<?php", ".php-version": "8.2 # ours",
          "composer.json": #"{"require": [], "require-dev": {"ext-xdebug": "*", "ext-none": "*"}}"#,
          ".python-version": "3.13", ".ruby-version": "ruby-1.8.7",
          ".env": "DB_HOST=127.0.0.1\nDB_PORT=16290\nMAIL_MAILER=log\nMAIL_PORT=16291\n",
        ])
      for line in [
        ".php-version asks for PHP 8.2, which is not installed: \(name) install php 8.2",
        ".python-version asks for Python 3.13, which is not installed: "
          + "\(name) install python 3.13",
        "xdebug is switched off for every PHP version: \(name) php ext on xdebug",
      ] {
        #expect(dev.contains(line), "\(line) in \(dev)")
      }
      #expect(dev.contains { $0.hasPrefix("none is asked for by composer.json") }, "\(dev)")
      let ruby = dev.first { $0.hasPrefix(".ruby-version asks for Ruby 1.8.7") } ?? ""
      #expect(ruby.contains("not offered") && !ruby.contains("install ruby"), "\(dev)")
      let ports = dev.filter { $0.contains("where nothing listens") }
      #expect(ports.count == 1 && ports[0].contains("port 16290 in DB_PORT"), "\(dev)")
      #expect(ports.first?.hasSuffix(": \(name) connections lines-dev") == true, "\(dev)")
      let old = try await check("lines-old-node", ["package.json": "{}", ".nvmrc": "18"])
      let node18 = old.first { $0.hasPrefix(".nvmrc asks for Node.js 18") } ?? ""
      #expect(node18.contains("offered: 26") && !node18.contains("install node"), "\(old)")
    }
  }

  @Test(.enabled(if: FileManager.default.fileExists(atPath: CombinationTests.catalogFolder.path)))
  func installWithoutALineTakesTheWholeLineOfPHPAndATwiceAskedOneIsTold() async throws {
    try await withModel([:], ports: ["phpPort": 16100, "mysqlPort": 16240]) { model, _, _ in
      let (newest, whole) = try await (
        #require(model.offers.first { $0.kind == .php }),
        #require(model.needs(of: .laravel).offers.first { $0.kind == .php })
      )
      try #require(newest.id != whole.id)
      let first = Task { await ask(model, "install", "php") }
      for _ in 0..<500 where !model.installing.contains(whole.id) && model.phpLines.isEmpty {
        try? await Task.sleep(for: .milliseconds(5))
      }
      try #require(model.installing.contains(whole.id))
      let second = await ask(model, "install", "php")
      #expect(second.status == 1, "\(second.text)")
      #expect(
        second.text.hasPrefix("PHP \(whole.entry.version) is being installed"), "\(second.text)")
      let said = await first.value
      #expect(said.status == 0, "\(said.text)")
      #expect(said.text.hasPrefix("PHP \(whole.entry.version) is installed"), "\(said.text)")
      let note = try #require(model.extensionNote(of: newest))
      #expect(said.text.contains(note), "\(said.text)")
      #expect(
        said.text.contains("install \(newest.kind.id) \(newest.title.dropFirst(4))"), "\(said.text)"
      )
      #expect(model.phpLines == [String(whole.title.dropFirst(4))])
      let again = await ask(model, "install", "php")
      #expect(again.status == 0 && again.text.contains("is installed already"), "\(again.text)")
    }
  }

  @Test(.enabled(if: PHP.lines(in: CombinationTests.installed).keys.contains("8.2")))
  func anOlderPHPLineBesideTheNewestChangesNoChoiceOfTheApp() async throws {
    try await withModel([:], ports: ["phpPort": 16100]) { model, _, _ in
      let offered = model.offers.filter { $0.kind == .php }.map(\.title)
      #expect(offered == ["8.6", "8.5", "8.4", "8.3", "8.2", "7.4"].map { "PHP \($0)" })
      #expect(model.basics.first { $0.kind == .php }?.title == "PHP 8.5")
      #expect(model.needs(of: .laravel).offers.map(\.title).contains("PHP 8.5"))
      for offer in model.offers where offer.kind == .php && offer.title != "PHP 8.6" {
        #expect(model.extensionNote(of: offer) == nil, "\(offer.title)")
      }
    }
    let lines = PHP.lines(in: CombinationTests.installed)
    #expect(PHP.toolLine(in: CombinationTests.installed) == "8.5")
    #expect(Set(lines.keys.map { PHP.port(of: $0, base: 9000) }).count == lines.count)
    #expect(PHP.port(of: "8.2", base: 9000) == 9082)
    #expect(PHP.extensions(of: try #require(lines["8.6"]))["apcu"] == "5.2.0")
  }
}
