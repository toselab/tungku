import Core
import Foundation
import Testing

@testable import App

extension LinesTests {
  private static let web = ["httpdPort": 16200, "httpsPort": 16201, "phpPort": 16100]

  private func json(_ model: AppModel, _ words: String...) async throws -> [String: Any] {
    let reply = await model.answer(ControlRequest(arguments: words + ["--json"], folder: "/"))
    #expect(reply.status == 0, "\(words): \(reply.text)")
    return try #require(
      try JSONSerialization.jsonObject(with: Data(reply.text.utf8)) as? [String: Any])
  }

  private func write(_ text: String, to file: URL) throws {
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(text.utf8).write(to: file)
  }

  @Test(.enabled(if: CombinationTests.has(.apache)))
  func aCommandThatEndsWithoutAnErrorIsStartedAgainWithTheSite() async throws {
    try await withModel(["httpd-2.4.72": "httpd"], ports: Self.web) { model, root, _ in
      let worker = "[ -e ran ] && exec sleep 600\ntouch ran\nsleep 5.5\n"
      let shop = try project(root, "fb-worker", ["index.html": "x", "worker.sh": worker])
      #expect(await ask(model, "site", "add", shop.path).status == 0)
      let added = await ask(
        model, "site", "commands", "fb-worker", "add", "Worker", "/bin/sh worker.sh")
      #expect(added.status == 0, "\(added.text)")
      var seen: [String] = []
      for _ in 0..<100 {
        seen.append(try #require(model.sites.first.map { model.status(of: $0).text }))
        try await Task.sleep(for: .milliseconds(100))
      }
      #expect(Set(seen).isSubset(of: ["Running", "Starting…"]), "\(Set(seen))")
      #expect(seen.contains("Starting…"))
      guard case .running = model.commandStates["fb-worker-worker"] else {
        Issue.record("\(String(describing: model.commandStates["fb-worker-worker"]))")
        return
      }
      #expect(await ask(model, "site", "commands", "fb-worker", "off", "Worker").status == 0)
      try await Task.sleep(for: .seconds(3))
      #expect(model.commandStates["fb-worker-worker"]?.isUp != true)

      let once = await ask(
        model, "site", "commands", "fb-worker", "add", "Once", "/usr/bin/true")
      #expect(once.status == 1 && once.text.contains("Ended by itself"), "\(once.text)")
      #expect(await ask(model, "status").text.contains("Once ended by itself"))
    }
  }

  @Test(.enabled(if: CombinationTests.has(.apache)))
  func aSiteWithACommandStartsWhenTheAppOpensUnlessThePersonChoseOtherwise() async throws {
    try await withModel(["httpd-2.4.72": "httpd"], ports: Self.web) { model, root, defaults in
      let store = SiteStore(folder: root.appending(path: "sites"))
      func atOpen(_ name: String) -> Bool? { store.all().first { $0.name == name }?.startsAtOpen }
      let worker = "/bin/sleep 600"
      for name in ["fb-first", "fb-later"] {
        let folder = try project(root, name, ["index.html": "x"])
        #expect(await model.addSite(Site(name: name, folder: folder), starting: false))
        #expect(atOpen(name) == nil)
      }
      #expect(await ask(model, "site", "commands", "fb-first", "add", "One", worker).status == 0)
      #expect(atOpen("fb-first") == true)
      #expect(await ask(model, "site", "info", "fb-first").text.contains("at-open\ton"))
      #expect(await ask(model, "site", "at-open", "fb-first", "off").status == 0)
      #expect(atOpen("fb-first") == false)
      #expect(await ask(model, "site", "commands", "fb-first", "add", "Two", worker).status == 0)
      #expect(atOpen("fb-first") == false)

      await model.change("fb-later") {
        $0.commands = [SiteCommand(name: "One", command: worker, runs: false)]
      }
      #expect(atOpen("fb-later") == nil)
      #expect(await ask(model, "site", "commands", "fb-later", "on", "One").status == 0)
      #expect(atOpen("fb-later") == true)

      await model.stopAll()
      var later = try #require(store.all().first { $0.name == "fb-later" })
      later.startsAtOpen = nil
      try store.save(later)
      let reopened = AppModel(defaults: defaults, dataRoot: root)
      #expect(reopened.startedSites == ["fb-later"])
      #expect(atOpen("fb-later") == true && atOpen("fb-first") == false)
      let site = try #require(reopened.sites.first { $0.name == "fb-later" })
      for _ in 0..<200 where reopened.status(of: site).level != .running {
        try await Task.sleep(for: .milliseconds(100))
      }
      #expect(reopened.status(of: site).text == "Running")
      #expect(reopened.commandStates["fb-later-one"]?.isUp == true)
      #expect(reopened.commandStates["fb-first-one"]?.isUp != true)
      await reopened.stopAll()
    }
  }

  @Test(.enabled(if: CombinationTests.has(.apache)))
  func theNewestLaravelLogIsTheOneThatIsRead() async throws {
    try await withModel(["httpd-2.4.72": "httpd"], ports: Self.web) { model, root, _ in
      let shop = try project(root, "fb-log", ["index.html": "x"])
      let folder = shop.appending(path: "storage/logs")
      let shown = { model.logSources.map(\.file).filter { $0.path.contains("/storage/logs/") } }
      #expect(await model.addSite(Site(name: "fb-log", folder: shop), starting: false))
      let site = try #require(model.sites.first)
      #expect(shown().isEmpty)
      for (name, age) in [
        ("laravel.log", 900.0), ("laravel-2026-12-24.log", 600), ("laravel-2026-12-25.log", 300),
        ("laravel-worker.log", 10), ("other-2026-12-26.log", 0),
      ] {
        let file = folder.appending(path: name)
        try write("from \(name)\n", to: file)
        try FileManager.default.setAttributes(
          [.modificationDate: Date.now - age], ofItemAtPath: file.path)
      }
      let newest = folder.appending(path: "laravel-2026-12-25.log")
      #expect(shown().map(\.lastPathComponent) == ["laravel-2026-12-25.log"])
      #expect(
        model.logs(of: site).filter { $0.path.contains("/storage/logs/") }.map(\.path)
          == [newest.path])
      #expect(await tell(model, "logs", "fb-log").text.contains("from laravel-2026-12-25.log"))
      try write("from the plain one\n", to: folder.appending(path: "laravel.log"))
      #expect(shown().map(\.lastPathComponent) == ["laravel.log"])
    }
  }

  @Test(.enabled(if: CombinationTests.has(.apache, .mysql)))
  func theProjectsOwnDatabaseUserIsShownAndKept() async throws {
    try await withModel(
      ["httpd-2.4.72": "httpd", "mysql-8.4.13.1": "mysql 8.4.13.1"],
      ports: Self.web.merging(["mysqlPort": 16230, "mysql-8_4Port": 16230]) { $1 }
    ) { model, root, _ in
      let mysql = try #require(model.services.first { $0.kind == .mysql })
      let own = """
        DB_CONNECTION=mysql
        DB_HOST=db.example
        DB_PORT=1
        DB_DATABASE=own_shop
        DB_USERNAME=shop_app
        DB_PASSWORD="s3cret#1"
        DATABASE_URL=mysql://shop_app:s3cret%231@db.example:1/own_shop

        """
      let shop = try project(root, "fb-own", ["index.html": "x", ".env": own])
      #expect(await model.addSite(Site(name: "fb-own", folder: shop), starting: false))
      for words in [[mysql.id, "fb-own"], [mysql.id, shop.path]] {
        let told = await model.answer(
          ControlRequest(arguments: ["connections"] + words, folder: "/"))
        #expect(told.status == 0, "\(told.text)")
        #expect(told.text.contains("user\tshop_app\t"), "\(told.text)")
        #expect(told.text.contains("DB_PORT=16230\nDB_DATABASE=own_shop\n"), "\(told.text)")
        #expect(!told.text.contains("s3cret") && !told.text.contains("root"), "\(told.text)")
      }
      #expect(await ask(model, "connections", mysql.id).text.contains("user\troot"))
      let row = try await json(model, "connections", mysql.id, "fb-own")["connections"]
      let first = try #require((row as? [[String: Any]])?.first)
      #expect(first["user"] as? String == "shop_app" && first["password"] == nil, "\(first)")

      var asked = ""
      model.asksPerson = { _, detail, _ in
        asked = detail
        return true
      }
      let written = await tell(model, "site", "write-env", "fb-own", mysql.id)
      #expect(written.status == 0, "\(written.text)")
      #expect(written.text.contains("own database user shop_app"), "\(written.text)")
      #expect(asked.contains("DB_PORT=16230") && !asked.contains("s3cret"), "\(asked)")
      let file = shop.appending(path: ".env")
      #expect(
        try String(contentsOf: file, encoding: .utf8)
          == own.replacing("DB_HOST=db.example", with: "DB_HOST=127.0.0.1")
          .replacing("DB_PORT=1\n", with: "DB_PORT=16230\n")
          .replacing("@db.example:1/", with: "@127.0.0.1:16230/"))
      let again = await ask(model, "site", "write-env", "fb-own", mysql.id)
      #expect(again.text.hasPrefix("Nothing to change"), "\(again.text)")

      let framework = """
        DB_USERNAME=postgres
        DATABASE_URL="postgresql://app:!ChangeMe!@127.0.0.1:5432/app?charset=utf8"

        """
      try write(framework, to: file)
      #expect(await ask(model, "site", "write-env", "fb-own", mysql.id).status == 0)
      let now = try String(contentsOf: file, encoding: .utf8)
      #expect(now.contains("DB_USERNAME=root\n"), "\(now)")
      #expect(now.contains("DATABASE_URL=mysql://root@127.0.0.1:16230/"), "\(now)")
    }
  }

  @Test(.enabled(if: CombinationTests.has(.apache)))
  func workersAreSuggestedByWhatTheProjectDefinesAndAFindingIsSetAside() async throws {
    try await withModel(["httpd-2.4.72": "httpd"], ports: Self.web) { model, root, _ in
      let shop = try project(
        root, "fb-queue",
        [
          "artisan": "<?php", ".env": "APP_KEY=x\nQUEUE_CONNECTION=redis\n",
          "composer.json": #"{"require": {"laravel/framework": "^12", "laravel/horizon": "^5"}}"#,
        ])
      #expect(await model.addSite(Site(name: "fb-queue", folder: shop), starting: false))
      let check = { await self.ask(model, "site", "check", "fb-queue").text }
      let suggested = {
        await self.ask(model, "site", "commands", "fb-queue").text
          .split(separator: "\n").first { $0.hasPrefix("Suggested: ") } ?? ""
      }
      let first = await check()
      #expect(first.contains("add Horizon \"php artisan horizon\""), "\(first)")
      #expect(await suggested().contains("php artisan horizon"))
      #expect(await !suggested().contains("queue:work"))
      #expect(!first.contains("schedule:work"))
      #expect(await !suggested().contains("schedule:work"))
      let routes = shop.appending(path: "routes/console.php")
      try write("<?php\n// Schedule::command('x')->daily();\n", to: routes)
      #expect(await !check().contains("schedule:work"))
      for (file, text) in [
        ("routes/console.php", "<?php\nSchedule::command('x')->daily();\n"),
        ("bootstrap/app.php", "<?php\n  ->withSchedule(function ($schedule) {})\n"),
        ("app/Console/Kernel.php", "<?php\n  $schedule->command('x')->daily();\n"),
      ] {
        try? FileManager.default.removeItem(at: routes)
        try write(text, to: shop.appending(path: file))
        let said = await check()
        #expect(said.contains("scheduled tasks on this Mac"), "\(file): \(said)")
        #expect(said.contains("php artisan schedule:work"), "\(file)")
        #expect(await suggested().contains("scheduled tasks on this Mac"), "\(file)")
        if file != "app/Console/Kernel.php" {
          try FileManager.default.removeItem(at: shop.appending(path: file))
        }
      }
      try write(
        #"{"require": {"laravel/framework": "^12"}}"#, to: shop.appending(path: "composer.json"))
      #expect(await check().contains("queue names"))
      #expect(await suggested().contains("queue names"))
      for (worker, runs) in [
        ("php artisan queue:listen --queue=high", true), ("php artisan horizon", true),
      ] {
        await model.change("fb-queue") {
          $0.commands = [SiteCommand(name: "Jobs", command: worker, runs: runs)]
        }
        #expect(await !check().contains("queue:work"), "\(worker)")
        #expect(await !suggested().contains("queue:work"), "\(worker)")
      }

      let kinds = await check()
      #expect(kinds.contains("--ignore") && kinds.contains("scheduler"), "\(kinds)")
      let aside = await ask(model, "site", "check", "fb-queue", "--ignore", "scheduler")
      #expect(aside.status == 0 && aside.text.hasSuffix("Set aside: scheduler"), "\(aside.text)")
      #expect(!aside.text.contains("schedule:work"))
      #expect(await ask(model, "site", "check", "fb-queue").text == aside.text)
      let object = try await json(model, "site", "check", "fb-queue")
      #expect(object["setAside"] as? [String] == ["scheduler"])
      let kept = (object["findings"] as? [[String: Any]])?.compactMap { $0["kind"] as? String }
      #expect(kept?.contains("scheduler") == false)
      let unknown = await ask(model, "site", "check", "fb-queue", "--ignore", "nothing")
      #expect(unknown.status == 64 && unknown.text.contains("scheduler"), "\(unknown.text)")
      model.defaults.set(false, forKey: "agentsMayChange")
      #expect(await tell(model, "site", "check", "fb-queue").status == 0)
      #expect(
        await tell(model, "site", "check", "fb-queue", "--heed", "scheduler").status == 77)
      let heeded = await ask(model, "site", "check", "fb-queue", "--heed", "scheduler")
      #expect(heeded.text.contains("schedule:work") && !heeded.text.contains("Set aside"))
    }
  }

  @Test(.enabled(if: CombinationTests.has(.apache, .php, .valkey)))
  func whatAChangingToolReadsIsReadByOneThatOnlyReads() async throws {
    try await withModel(
      ["httpd-2.4.72": "httpd", "php-8.6.1": "php", "valkey-9.2.2": "valkey"],
      ports: Self.web.merging(["valkeyPort": 16205]) { $1 }
    ) { model, root, _ in
      let shop = try project(root, "fb-read", ["index.html": "x"])
      #expect(await model.addSite(Site(name: "fb-read", folder: shop), starting: false))
      model.defaults.set(false, forKey: "agentsMayChange")
      let tool = try #require(MCP.tools.first { $0.name == "read_settings" })
      for (what, name) in [
        ("site-commands", "fb-read"), ("site-uses", "fb-read"), ("site-env", "fb-read"),
        ("site-queries", "fb-read"), ("php-extensions", "8.6"), ("php-settings", "8.6"),
        ("php-limits", nil), ("service-settings", "valkey-9"), ("install", nil),
      ] {
        let words = tool.words(["what": what].merging(name.map { ["name": $0] } ?? [:]) { $1 })
        let reply = await model.answer(
          ControlRequest(arguments: words, folder: "/", isAgent: true))
        #expect(reply.status == 77, "agents are not let in yet: \(words)")
        model.defaults.set(true, forKey: "agentsAllowed")
        let read = await model.answer(
          ControlRequest(arguments: words, folder: "/", isAgent: true))
        #expect(read.status == 0 && !read.text.isEmpty, "\(words): \(read.text)")
        model.defaults.set(false, forKey: "agentsAllowed")
      }
    }
  }
}

extension CombinationTests {
  @Test(.enabled(if: has(.apache, .php)))
  func anUpdateIsOfOneLineAndSaysWhichExtensionsItAdds() async throws {
    try await withModel(own: ["httpd": 1, "php": 3], catalog: true) { model, root in
      func ask(_ words: String...) async -> ControlReply {
        await model.answer(ControlRequest(arguments: words, folder: "/"))
      }
      func change(_ line: String) throws -> InstalledProgram {
        let program = try #require(
          Locations(root: root).allInstalled("php").first { $0.version.hasPrefix(line) })
        try Data("1".utf8).write(to: program.directory.appending(path: Locations.buildFile))
        let files = FileManager.default
        let extensions = program.directory.appending(path: "lib/php/extensions")
        for api in try files.contentsOfDirectory(atPath: extensions.path) {
          try files.removeItem(at: extensions.appending(path: "\(api)/swoole.so"))
        }
        return program
      }
      let (newer, older) = (try change("8.5."), try change("8.4."))
      let row = "php\t8.5\t\(newer.version)\t\(newer.version), a newer build of it\tadds swoole"
      let listed = await ask("updates").text
      #expect(listed.contains(row), "\(listed)")
      let object = try JSONSerialization.jsonObject(
        with: Data(await ask("updates", "--json").text.utf8))
      let rows = (object as? [String: Any])?["updates"] as? [[String: Any]]
      #expect(rows?.first { $0["line"] as? String == "8.5" }?["adds"] as? [String] == ["swoole"])
      #expect(
        model.updates.first { $0.kind == .php && $0.installed == newer.version }?.words.contains(
          "Swoole") == true)

      let shop = try folder(
        root, "fb-octane",
        [
          "artisan": "<?php", ".env": "APP_KEY=x\n",
          "composer.json": #"{"require": {"laravel/octane": "^2.28"}}"#,
        ])
      var site = Site(name: "fb-octane", folder: shop)
      site.php = "8.5"
      #expect(await model.addSite(site, starting: false))
      let octane = {
        await ask("site", "check", "fb-octane").text.split(separator: "\n")
          .filter { $0.contains("Octane") }
      }
      let update = "\(appName.lowercased()) update php 8.5"
      let steps = await octane()
      #expect(steps.count == 1 && steps.first?.hasSuffix(update) == true, "\(steps)")
      for (server, name) in [("frankenphp", "FrankenPHP"), ("roadrunner", "RoadRunner")] {
        try Data("APP_KEY=x\nOCTANE_SERVER=\(server)\n".utf8).write(
          to: shop.appending(path: ".env"))
        let said = await octane()
        #expect(said.count == 1 && said.first?.contains(name) == true, "\(said)")
        #expect(said.first?.contains("not offered") == true, "\(said)")
        #expect(said.first?.contains("Swoole") == true, "\(said)")
        #expect(said.first?.contains("step 1") == false, "\(said)")
      }

      let missing = await ask("update", "php", "8.1")
      #expect(missing.status == 1 && missing.text.contains("8.6, 8.5, 8.4"), "\(missing.text)")
      let done = await ask("update", "php", "8.4")
      #expect(done.status == 0 && done.text == "php \(older.version)", "\(done.text)")
      let build = { (program: InstalledProgram) in
        try String(
          contentsOf: program.directory.appending(path: Locations.buildFile), encoding: .utf8)
      }
      #expect(try build(newer) == "1")
      #expect(try build(older) != "1")
    }
  }

  @Test(.enabled(if: has(.apache, .php, .mysql, .mariadb)))
  func aServersOwnFileIsReadAtEachStartAndWhenItChanges() async throws {
    let files = FileManager.default
    try await withModel(own: ["httpd": 1, "php": 1, "mysql": 1, "mariadb": 1]) { model, root in
      func restart(_ name: String) async {
        let reply = await model.answer(ControlRequest(arguments: ["restart", name], folder: "/"))
        #expect(reply.status == 0, "\(name): \(reply.text)")
      }
      let ids = model.services.filter { $0.kind == .mysql || $0.kind == .mariadb }.map(\.id)
      #expect(ids.count == 2)
      for id in ids {
        let current = { @MainActor in model.services.first { $0.id == id } }
        let memory = { @MainActor () async throws -> String in
          let server = try #require(current())
          let isRunning = await running(server)
          #expect(isRunning, "\(id)")
          return try await ask(server, "SELECT @@innodb_buffer_pool_size")
        }
        let server = try #require(current())
        let file = try #require(
          server.kind.extraSettings(of: server.program, in: Locations(root: root)))
        let write = { (size: String) in
          try Data("[mysqld]\ninnodb_buffer_pool_size = \(size)\n".utf8).write(to: file)
        }
        #expect(try await memory() == "134217728", "\(id)")
        #expect(!files.fileExists(atPath: file.path))
        try write("256M")
        await restart(id)
        #expect(try await memory() == "268435456", "\(id), made by hand, then restart")
        try files.removeItem(at: file)
        await restart(id)
        #expect(try await memory() == "134217728", "\(id), removed, then restart")
        try write("384M")
        await model.applyEditedServerSettings()
        #expect(try await memory() == "402653184", "\(id), made by hand, then a look")
        let before = current()?.state
        await model.applyEditedServerSettings()
        #expect(current()?.state == before, "\(id), nothing changed")
        try write("512M")
        await restart(id)
        let started = current()?.state
        await model.applyEditedServerSettings()
        #expect(current()?.state == started, "\(id), read by the restart already")
        #expect(try await memory() == "536870912", "\(id)")
        try files.removeItem(at: file)
        await model.applyEditedServerSettings()
        #expect(try await memory() == "134217728", "\(id), removed, then a look")
        await current()?.stop()
      }

      let line = try #require(model.phpLines.first)
      let shop = try folder(root, "ct-own", ["probe.php": Self.probePage])
      #expect(await model.addSite(Site(name: "ct-own", folder: shop, php: line)))
      let first = await seen(root, "ct-own") { _ in true }
      let own = PHP.extraSettings(of: line, in: Locations(root: root))
      let inTerminal = {
        try await run(
          model.launcherFolder.appending(path: "php\(line)"),
          ["-r", "echo ini_get('memory_limit');"])
      }
      try files.createDirectory(
        at: own.deletingLastPathComponent(), withIntermediateDirectories: true)
      let web = try #require(model.webService)
      try Data("memory_limit = 77M\n".utf8).write(to: own)
      await restart(web.id)
      #expect(await seen(root, "ct-own") { $0.memory == "77M" }?.memory == "77M")
      #expect(try await inTerminal() == "77M")
      try Data("memory_limit = 78M\n".utf8).write(to: own)
      await restart("ct-own")
      #expect(await seen(root, "ct-own") { $0.memory == "78M" }?.memory == "78M")
      #expect(try await inTerminal() == "78M")
      try files.removeItem(at: own)
      model.applyEditedSettings()
      let last = await seen(root, "ct-own") { $0.memory == first?.memory }
      #expect(last?.memory == first?.memory)
      #expect(try await inTerminal() != "78M")
    }
  }
}
