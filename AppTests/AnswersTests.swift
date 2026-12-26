import Core
import Foundation
import Testing

@testable import App

extension LinesTests {
  func tell(_ model: AppModel, _ words: String...) async -> ControlReply {
    model.defaults.set(true, forKey: "agentsAllowed")
    return await model.answer(ControlRequest(arguments: words, folder: "/", isAgent: true))
  }

  func project(_ root: URL, _ name: String, _ files: [String: String]) throws -> URL {
    let folder = root.appending(path: name)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    for (file, text) in files { try Data(text.utf8).write(to: folder.appending(path: file)) }
    return folder
  }

  @Test(.enabled(if: CombinationTests.has(.apache, .valkey)))
  func aSiteWhoseOwnServerNeverListensIsNotToldAsRunning() async throws {
    try await withModel(
      ["httpd-2.4.72": "httpd", "valkey-9.2.2": "valkey"],
      ports: ["httpdPort": 16200, "httpsPort": 16201, "valkeyPort": 16205, "phpPort": 16100]
    ) { model, root, _ in
      let shop = try project(root, "ln-shop", ["index.html": "x"])
      #expect(await ask(model, "site", "add", shop.path).status == 0)
      for (port, holder) in [(16200, "Apache"), (16201, "Apache"), (16205, "Valkey")] {
        let refused = await ask(model, "site", "port", "ln-shop", String(port))
        #expect(refused.status == 1, "\(refused.text)")
        #expect(refused.text.contains("\(port) belongs to \(holder)"), "\(refused.text)")
      }
      #expect(model.sites.first?.proxy == nil)

      let failed = await ask(
        model, "site", "commands", "ln-shop", "add", "Worker", "/nowhere/at-all --now")
      #expect(failed.status == 1, "\(failed.text)")
      #expect(failed.text.contains("Stopped unexpectedly"), "\(failed.text)")
      #expect(failed.text.contains("ln-shop-worker.log"), "\(failed.text)")
      let worker = await ask(model, "site", "check", "ln-shop").text
      #expect(
        worker.contains("Worker stopped by itself")
          && worker.contains(": \(appName.lowercased()) restart ln-shop"), "\(worker)")
      #expect(await ask(model, "site", "commands", "ln-shop", "remove", "Worker").status == 0)

      #expect(await ask(model, "site", "port", "ln-shop", "16250").status == 0)
      let alone = await ask(model, "restart", "ln-shop")
      #expect(alone.status == 1 && alone.text.contains("site commands ln-shop add Server"))
      let slow = await ask(
        model, "site", "commands", "ln-shop", "add", "Slow", "/bin/sleep", "300")
      #expect(slow.status == 0, "\(slow.text)")
      let words = "nothing listens on its port 16250"
      let started = await ask(model, "restart", "ln-shop")
      #expect(started.status == 1 && started.text.contains(words), "\(started.text)")
      let status = await tell(model, "status", "--json").text
      #expect(status.contains(words), "\(status)")
      #expect(model.object(of: try #require(model.sites.first))["running"] as? Bool == false)
      #expect(await ask(model, "site", "check", "ln-shop").text.contains(words))
      #expect(await ask(model, "site", "info", "ln-shop").text.contains(words))

      let clock = ContinuousClock.now
      let start = Task { await self.ask(model, "restart", "ln-shop") }
      for _ in 0..<200 where !model.startingSites.contains("ln-shop") {
        try await Task.sleep(for: .milliseconds(10))
      }
      let stopped = await ask(model, "stop", "ln-shop")
      let answered = await start.value
      #expect(stopped.status == 0 && stopped.text.contains("Stopped"), "\(stopped.text)")
      #expect(answered.status == 1 && answered.text.contains("a stop was asked"), "\(answered)")
      #expect(ContinuousClock.now - clock < .seconds(10) && model.stopsAsked.isEmpty)
    }
  }

  @Test(.enabled(if: CombinationTests.has(.php)))
  func phpItselfIsAskedBeforeALineIsWrittenAndHelpWritesNothing() async throws {
    try await withModel(["php-8.5.14": "php"], ports: ["phpPort": 16100]) { model, _, _ in
      let line = try #require(model.phpLines.first)
      let file = model.extraSettings(ofPHP: line)
      let text = { (try? String(contentsOf: file, encoding: .utf8)) ?? "" }
      let before = text()
      let help = await ask(model, "php", "ini", line, "memory_limit", "--help")
      #expect(help.status == 0 && help.text.contains("php ini <line>"), "\(help.text)")
      #expect(await ask(model, "php", "ini", line, "memory_limit", "--all").status == 64)
      for (key, value, reason) in [
        ("memory_limit", "12 bananas", "Invalid quantity"), ("nosuch.key", "1", "knows no setting"),
        ("display_errors", "(", "syntax error"), ("extension", "nosuch", "nosuch"),
        ("date.timezone", "Mars/Olympus", "Mars/Olympus"),
      ] {
        let refused = await ask(model, "php", "ini", line, key, value)
        #expect(refused.status == 1 && refused.text.contains(reason), "\(key): \(refused.text)")
        #expect(refused.text.hasSuffix("Nothing was changed."), "\(refused.text)")
      }
      #expect(text() == before)
      for (key, value) in [
        ("memory_limit", "300M"), ("error_reporting", "E_ALL & ~E_NOTICE"),
        ("pcre.jit", "1"), ("xdebug.mode", "develop"),
      ] {
        let set = await ask(model, "php", "ini", line, key, value)
        #expect(set.status == 0 && text().contains("\(key) = \(value)\n"), "\(set.text)")
      }

      let whole = try #require(model.phpVersions[line])
      #expect(await ask(model, "php", "ini", whole).status == 0)
      #expect(await ask(model, "logs", line).status == 0)
      #expect(await ask(model, "logs", "php-\(line)").status == 0)
      let xdebug = await ask(model, "php", "ext", "on", "xdebug", line)
      #expect(xdebug.text == "xdebug\ton\tevery PHP version", "\(xdebug.text)")
      let bare = await ask(model, "use", "php")
      #expect(bare.status == 64 && bare.text.contains("use php <line>"), "\(bare.text)")
      #expect(await ask(model, "use", "php", whole).text.hasPrefix("No site serves /"))
      let older = await ask(model, "use", "php", "8.2")
      #expect(older.text.contains("PHP 8.2 is not installed"), "\(older.text)")
      #expect(older.text.contains("install php 8.2"), "\(older.text)")
      let agent = await tell(model, "php", "ext", "on", "redis", "8.2").text
      #expect(agent.contains(#"install {"line": "8.2", "name": "php"}"#), "\(agent)")
    }
  }

  @Test(.enabled(if: CombinationTests.has(.apache, .php)))
  func aPHPThatSitesUseIsNotRemovedByACommand() async throws {
    try await withModel(
      ["httpd-2.4.72": "httpd", "php-8.6.1": "php"],
      ports: ["httpdPort": 16200, "httpsPort": 16201, "phpPort": 16100]
    ) { model, root, _ in
      let line = try #require(model.phpLines.first)
      let shop = try project(root, "ln-php", ["index.php": "<?php echo 'x';"])
      #expect(await model.addSite(model.suggestion(for: shop), starting: false))
      let refused = await ask(model, "remove", "php", line)
      #expect(refused.status == 1 && model.phpLines == [line], "\(refused.text)")
      #expect(refused.text.contains("is used by: ln-php.local"), "\(refused.text)")
      #expect(refused.text.contains("use php <line> --site"), "\(refused.text)")
      await model.change("ln-php") { $0.php = nil }
      #expect(await ask(model, "remove", "php", line).status == 0 && model.phpLines.isEmpty)
    }
  }

  @Test func nothingInstalledIsAnswerEnough() async throws {
    try await withModel([:], ports: ["phpPort": 16100]) { model, _, _ in
      for verb in ["start", "stop"] {
        let all = await ask(model, verb, "all")
        #expect(all.status == 0 && all.text.contains("nothing to \(verb)"), "\(all.text)")
      }
      #expect(await ask(model, "status").text.isEmpty)
      #expect(await ask(model, "db", "list").text.isEmpty)
      let status = await tell(model, "status").text
      #expect(status.contains(#"install {"name": "httpd"}"#), "\(status)")
      #expect(await tell(model, "db", "list").text.hasPrefix("No database server runs"))
      for (part, title) in [("languages", "Languages\tnone"), ("tools", "Tools\tnone")] {
        let told = await ask(model, "features", part)
        #expect(told.status == 0 && told.text == title, "\(told.text)")
      }
      let parts = try #require(MCP.tools.first { $0.name == "features" }?.properties.first)
      for part in ["sites", "languages", "php", "tools", "programs", "not-offered"] {
        #expect(parts.description.contains(part), "\(part)")
      }
      #expect(await tell(model, "logs", "x").text.hasSuffix("Try: none"))
      #expect(AppModel.word(ofAgent: "GitHub Copilot (VS Code)") == "github-copilot-vs-code")
    }
  }

  @Test(.enabled(if: FileManager.default.fileExists(atPath: CombinationTests.catalogFolder.path)))
  func mysqlWithoutALineIsTheOneWelcomeTakes() async throws {
    try await withModel([:], ports: ["mysqlPort": 16240, "phpPort": 16100]) { model, _, _ in
      var asked = ""
      model.asksPerson = { question, detail, _ in
        asked = "\(question)\n\(detail)"
        return false
      }
      model.defaults.set(true, forKey: "agentsMayInstall")
      #expect(await tell(model, "install", "mysql").status == 77)
      #expect(asked.contains("MySQL 8.4"), "\(asked)")
      #expect(!asked.contains("This question can be switched off"), "\(asked)")
    }
  }

  @Test(.enabled(if: CombinationTests.has(.postgresql, .mongodb)))
  func databasesAreToldInThePersonsWords() async throws {
    try await withModel(
      [
        "postgresql-19.0": "postgresql", "postgresql-18.7": "postgresql",
        "mongodb-9.0.9": "mongodb",
      ],
      ports: ["postgresqlPort": 16220, "postgresql-18Port": 16222, "mongodbPort": 16223]
    ) { model, _, _ in
      let stopped = await ask(model, "db", "create", "shop", "postgresql-19")
      #expect(stopped.status == 1 && stopped.text.contains("start postgresql-19"))
      #expect(await ask(model, "start", "all").status == 0)
      #expect(await ask(model, "db", "create", "shop", "postgresql-19").status == 0)
      let twice = await ask(model, "db", "create", "shop", "postgresql-19")
      #expect(twice.status == 1 && twice.text.contains("has a database shop already"))
      let raw = await ask(model, "db", "create", "postgres", "postgresql-19")
      #expect(raw.status == 1, "\(raw.text)")
      #expect(raw.text.hasPrefix("postgres was not created on PostgreSQL 19: "), "\(raw.text)")
      #expect(raw.text.contains("already exists") && !raw.text.contains("failed ("), "\(raw.text)")
      #expect(await ask(model, "stop", "postgresql-18").status == 0)
      let listed = await ask(model, "db", "list")
      #expect(listed.text == "postgresql-19\tshop", "\(listed.text)")
      #expect(listed.note == "Stopped, so not asked: postgresql-18", "\(listed.note ?? "")")
      #expect(await tell(model, "db", "list").text.hasSuffix("not asked: postgresql-18"))
      #expect(await ask(model, "db", "list", "--json").text.contains("\"postgresql-18\""))
      #expect(await ask(model, "start", "postgresql-18").status == 0)
      let gone = await ask(model, "db", "backup", "none_here", "postgresql-19")
      #expect(gone.status == 1 && gone.text.hasSuffix("Here: shop"), "\(gone.text)")

      let of = await ask(model, "connections", "postgresql", "shop").text
      #expect(of.contains("PostgreSQL 19") && !of.contains("PostgreSQL 18"), "\(of)")
      let nowhere = await ask(model, "connections", "postgresql", "shop2").text
      #expect(nowhere.contains("db create shop2 <server>"), "\(nowhere)")

      let shell = model.launcherFolder.appending(path: "mongosh").path
      try Tool.run(
        shell, ["mongo_shop", "--quiet", "--eval", "db.a.insertOne({a: 1})"],
        environment: ["HOME": model.dataFolder.path])
      let list = await ask(model, "db", "list").text.split(separator: "\n")
      #expect(list.count == 2, "\(list)")
      #expect(list.contains { $0.hasSuffix("\tmongo_shop") }, "\(list)")
      let made = await ask(model, "db", "create", "more", "mongodb")
      #expect(made.status == 1 && made.text.contains("at the first write"), "\(made.text)")
      #expect(await ask(model, "db", "backup", "mongo_shop").status == 0)
    }
  }

  @Test(.enabled(if: CombinationTests.has(.apache, .nginx)))
  func nginxIsUpdatedWhileTheWebServerStarts() async throws {
    try await withModel(
      ["httpd-2.4.72": "httpd", "nginx-1.29.0": "nginx"],
      ports: ["httpdPort": 16200, "httpsPort": 16201, "nginx-1_29Port": 16202, "phpPort": 16100]
    ) { model, root, _ in
      let shop = try project(root, "ln-ngx", ["index.html": "it works"])
      var site = Site(name: "ln-ngx", folder: shop)
      site.server = "nginx"
      #expect(await model.addSite(site))
      await model.stopAll()
      let web = try #require(model.webService)
      let opening = Task { await web.toggle() }
      for _ in 0..<100 where !web.isChanging { try await Task.sleep(for: .milliseconds(1)) }
      #expect(await model.installUpdates(of: "nginx").count == 1)
      await opening.value
      #expect(await running(model.webService), "\(model.webService?.status ?? "")")
      #expect(await model.start(try #require(model.sites.first)))
      let nginx = model.services.filter { $0.kind == .nginx }
      #expect(nginx.map(\.id) == ["nginx-1.30"])
      #expect(await running(nginx.first), "\(nginx.first?.status ?? "")")
    }
  }
}
