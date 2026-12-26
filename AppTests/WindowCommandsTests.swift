import Core
import Foundation
import Testing

@testable import App

extension LinesTests {
  private static let web = ["httpdPort": 16200, "httpsPort": 16201, "phpPort": 16100]

  private func object(_ model: AppModel, _ words: String...) async throws -> [String: Any] {
    let reply = await model.answer(ControlRequest(arguments: words + ["--json"], folder: "/"))
    #expect(reply.status == 0, "\(words): \(reply.text)")
    return try #require(
      try JSONSerialization.jsonObject(with: Data(reply.text.utf8)) as? [String: Any])
  }

  @Test(.enabled(if: CombinationTests.has(.apache, .php)))
  func whatServesASiteItsFolderAndItsAddressesAreSetByCommand() async throws {
    try await withModel(
      ["httpd-2.4.72": "httpd", "php-8.6.1": "php"], ports: Self.web
    ) { model, root, _ in
      let shop = try project(root, "wc-shop", ["index.html": "x"])
      let inside = shop.appending(path: "public")
      try FileManager.default.createDirectory(at: inside, withIntermediateDirectories: true)
      #expect(await ask(model, "site", "add", shop.path).status == 0)
      let read = { (word: String) in await self.ask(model, "site", word, "wc-shop").text }
      #expect(await read("type") == "files")
      #expect(await read("web-root") == "none")
      #expect(await read("addresses") == "none")

      let app = await ask(model, "site", "type", "wc-shop", "app")
      let port = try #require(model.sites.first?.proxy)
      #expect(app.status == 0 && app.text.hasPrefix("app\nport\t\(port)\t"), "\(app.text)")
      #expect(app.text.contains("site commands wc-shop add Server"), "\(app.text)")
      #expect(model.sites.first?.environment == ["PORT": "\(port)"])
      #expect(await ask(model, "site", "port", "wc-shop", "16250").status == 0)
      #expect(model.sites.first?.environment == ["PORT": "16250"])
      #expect(await ask(model, "site", "type", "wc-shop", "php").text == "php")
      let site = try #require(model.sites.first)
      #expect(site.php == model.phpLines.first && site.proxy == nil && site.environment == nil)
      #expect(await ask(model, "site", "type", "wc-shop", "files").text == "files")
      #expect(model.sites.first?.php == nil)
      #expect(await ask(model, "site", "type", "wc-shop", "ruby").status == 64)

      #expect(await ask(model, "site", "web-root", "wc-shop", "public").text == "public")
      #expect(model.sites.first?.documentRoot.lastPathComponent == "public")
      let nowhere = await ask(model, "site", "web-root", "wc-shop", "web")
      #expect(nowhere.status == 1 && nowhere.text.contains("public folder does not exist"))
      #expect(await ask(model, "site", "web-root", "wc-shop", "../x").status == 1)
      #expect(await ask(model, "site", "web-root", "wc-shop", "none").text == "none")

      let more = await ask(model, "site", "addresses", "wc-shop", "api.wc-shop,b.wc-shop.local")
      #expect(more.text == "api.wc-shop.local, b.wc-shop.local", "\(more.text)")
      #expect(await ask(model, "site", "addresses", "wc-shop", "Bad_Name").status == 1)
      #expect(model.sites.first?.extraNames == ["api.wc-shop.local", "b.wc-shop.local"])
      #expect(await ask(model, "site", "info", "api.wc-shop.local").text.contains("type\tfiles"))
      #expect(await ask(model, "site", "addresses", "wc-shop", "none").text == "none")

      #expect(await tell(model, "site", "type", "wc-shop").status == 0)
      model.defaults.set(false, forKey: "agentsMayChange")
      #expect(await tell(model, "site", "type", "wc-shop").status == 0)
      #expect(await tell(model, "site", "type", "wc-shop", "php").status == 77)
    }
  }

  @Test(.enabled(if: CombinationTests.has(.apache)))
  func aWorktreesAddressIsToldAndItsSettingsAreItsSites() async throws {
    try await withModel(["httpd-2.4.72": "httpd"], ports: Self.web) { model, root, _ in
      let shop = try project(root, "wc-tree", ["index.html": "main"])
      let tree = try project(shop, "copies", ["index.html": "fix"])
      let kept = shop.appending(path: ".git/worktrees/fix")
      try FileManager.default.createDirectory(at: kept, withIntermediateDirectories: true)
      try Data("\(tree.path)/.git\n".utf8).write(to: kept.appending(path: "gitdir"))
      try Data("ref: refs/heads/fix/login\n".utf8).write(to: kept.appending(path: "HEAD"))
      #expect(await ask(model, "site", "add", shop.path).status == 0)
      let url = "https://fix-login.wc-tree.local:16201"
      #expect(await ask(model, "status").text.contains("branch\tfix-login.wc-tree\t\(url)\t"))
      #expect(await ask(model, "site", "info", "wc-tree").text.contains("branch\t\(url)\t"))
      for name in [tree.path, url, "fix-login.wc-tree"] {
        let info = await ask(model, "site", "info", name)
        #expect(info.status == 0 && info.text.contains("address\t\(url)\n"), "\(info.text)")
        #expect(info.text.contains("branch of\twc-tree\n"), "\(info.text)")
      }
      let row = try await object(model, "site", "info", tree.path)
      #expect(row["branchOf"] as? String == "wc-tree" && row["address"] as? String == url)
      #expect(try await object(model, "site", "info", shop.path)["branchOf"] == nil)
      let refused = await ask(model, "site", "port", tree.path, "4100")
      #expect(refused.status == 1 && refused.text.contains("is a git worktree of wc-tree"))
      #expect(await ask(model, "use", "apache", tree.path).text.contains("name that site"))
      #expect(model.sites.first?.proxy == nil)
    }
  }

  @Test(.enabled(if: CombinationTests.has(.apache, .valkey)))
  func aServersPortIsChangedByCommand() async throws {
    try await withModel(
      ["httpd-2.4.72": "httpd", "valkey-9.2.2": "valkey"],
      ports: Self.web.merging(["valkeyPort": 16205]) { $1 }
    ) { model, root, _ in
      let env = "CACHE_STORE=redis\nREDIS_HOST=127.0.0.1\nREDIS_PORT=16205\n"
      let shop = try project(root, "wc-port", ["index.html": "x", ".env": env])
      #expect(await ask(model, "site", "add", shop.path).status == 0)
      let listed = await ask(model, "set", "valkey").text
      #expect(listed.contains("port\t16205\ta free port from 1024\t"), "\(listed)")
      #expect(await ask(model, "set", "httpd").text.contains("https-port\t16201\t"))
      #expect(await ask(model, "set", "valkey", "port", "80").status == 64)
      let held = await ask(model, "set", "valkey", "port", "16201")
      #expect(held.status == 1 && held.text.contains("16201 belongs to Apache"), "\(held.text)")
      #expect(await ask(model, "set", "httpd", "port", "16201").status == 1)
      #expect(await ask(model, "start", "valkey").status == 0)

      var asked = ""
      model.asksPerson = { question, detail, _ in
        asked = "\(question)\n\(detail)"
        return false
      }
      #expect(await tell(model, "set", "valkey", "port", "16206").status == 77)
      #expect(asked.contains("Valkey") && asked.contains("port: 16205 → 16206"), "\(asked)")
      #expect(model.services.first { $0.kind == .valkey }?.port == 16205)

      let moved = await ask(model, "set", "valkey", "port", "16206")
      #expect(moved.status == 0 && moved.text.contains("port\t16206"), "\(moved.text)")
      #expect(moved.text.contains("The .env of wc-port names port 16205"), "\(moved.text)")
      #expect(somethingListens(on: 16206) && !somethingListens(on: 16205))

      let https = await ask(model, "set", "httpd", "https-port", "16203")
      #expect(https.status == 0, "\(https.text)")
      #expect(https.text.contains("site\twc-port\thttps://wc-port.local:16203"), "\(https.text)")
      #expect(model.httpsPort == 16203 && somethingListens(on: 16203))
    }
  }

  @Test(.enabled(if: CombinationTests.has(.php)))
  func theLimitsOfPHPAreSetByCommand() async throws {
    try await withModel(["php-8.5.14": "php"], ports: ["phpPort": 16100]) { model, _, _ in
      let read = await ask(model, "php", "limits")
      #expect(read.text == "memory\t512 MB\nupload\t256 MB\nlongest-request\t120 s\nerrors\ton")
      let set = await ask(model, "php", "limits", "memory", "1024")
      #expect(set.status == 0 && set.text.hasSuffix("It was 512 MB."), "\(set.text)")
      #expect(await ask(model, "php", "limits", "errors", "off").status == 0)
      #expect(model.phpOptions.memoryMegabytes == 1024 && !model.phpOptions.showsErrors)
      for (word, value) in [
        ("memory", "1G"), ("memory", "8"), ("upload", "4096"), ("errors", "maybe"), ("jit", "1"),
      ] {
        #expect(await ask(model, "php", "limits", word, value).status == 64, "\(word)")
      }
      let row = try await object(model, "php", "limits")
      #expect(row["memoryMegabytes"] as? Int == 1024 && row["showsErrors"] as? Bool == false)
      model.defaults.set(false, forKey: "agentsMayChange")
      #expect(await tell(model, "php", "limits").status == 0)
      #expect(await tell(model, "php", "limits", "memory", "512").status == 77)
    }
  }

  @Test(.enabled(if: PHP.lines(in: CombinationTests.installed).keys.contains("7.4")))
  func anOldPHPLineRefusesAValueThatIsNoNumber() async throws {
    let version = PHP.lines(in: CombinationTests.installed)["7.4"]?.version ?? ""
    try await withModel(
      ["php-\(version)": "php \(version)"], ports: ["phpPort": 16100]
    ) { model, _, _ in
      for (key, value) in [
        ("memory_limit", "12 bananas"), ("max_execution_time", "ten"), ("display_errors", "1x"),
      ] {
        let refused = await ask(model, "php", "ini", "7.4", key, value)
        #expect(refused.status == 1, "\(key): \(refused.text)")
        #expect(refused.text.hasSuffix("Nothing was changed."), "\(refused.text)")
      }
      for (key, value) in [
        ("memory_limit", "300M"), ("max_execution_time", "30"), ("display_errors", "stderr"),
        ("error_reporting", "E_ALL & ~E_NOTICE"), ("log_errors", "On"),
        ("date.timezone", "Europe/Paris"),
      ] {
        let set = await ask(model, "php", "ini", "7.4", key, value)
        #expect(set.status == 0, "\(key): \(set.text)")
      }
    }
  }

  @Test(.enabled(if: CombinationTests.has(.apache, .php)))
  func aProjectFromGitIsClonedServedAndChecked() async throws {
    try await withModel(
      ["httpd-2.4.72": "httpd", "php-8.6.1": "php"], ports: Self.web
    ) { model, root, _ in
      let origin = try project(
        root, "WC_Origin",
        ["index.php": "<?php echo 'x';", "composer.json": #"{"require": {"ext-nothere": "*"}}"#])
      let app = try project(root, "wc-app", ["server.ts": "", "deno.json": "{}"])
      for folder in [origin, app] {
        for words in [["init", "--quiet"], ["add", "."], ["commit", "--quiet", "-m", "first"]] {
          _ = try Tool.run(
            "/usr/bin/git",
            ["-c", "user.name=Test", "-c", "user.email=test@example.invalid"] + words, in: folder)
        }
      }
      #expect(await ask(model, "site", "clone").status == 64)
      let unset = await ask(model, "site", "clone", origin.path)
      #expect(unset.status == 1 && unset.text.hasPrefix("Choose the projects folder first"))
      let projects = root.appending(path: "projects")
      model.defaults.set(projects.path, forKey: "projectsFolder")
      let none = await ask(model, "site", "clone", root.appending(path: "nowhere").path)
      #expect(none.status == 1 && model.sites.isEmpty, "\(none.text)")

      let done = await ask(model, "site", "clone", origin.path)
      let folder = projects.appending(path: "wc-origin")
      #expect(done.text.contains("https://wc-origin.local:16201"), "\(done.text)")
      #expect(done.text.contains("folder\t\(folder.path)"), "\(done.text)")
      #expect(done.text.contains("What it needs:\n") && done.text.contains("nothere"))
      #expect(model.sites.first?.php == model.phpLines.first && model.siteWork == nil)
      #expect(await ask(model, "site", "clone", origin.path).text.hasSuffix("already exists."))

      var asked = ""
      model.asksPerson = { _, detail, _ in
        asked = detail
        return false
      }
      let refused = await tell(model, "site", "clone", app.path, "wc-deno")
      #expect(refused.status == 77 && asked.contains("deno serve"), "\(refused.text) \(asked)")
      #expect(refused.text.contains("and is not served"), "\(refused.text)")
      #expect(model.sites.map(\.name) == ["wc-origin"])
      model.defaults.set(false, forKey: "agentsMayCreate")
      #expect(await tell(model, "site", "clone", app.path, "wc-more").status == 77)
      #expect(!FileManager.default.fileExists(atPath: projects.appending(path: "wc-more").path))
    }
  }

  @Test func theBackupsAreListedWithoutTheirServer() async throws {
    try await withModel([:], ports: ["phpPort": 16100]) { model, _, _ in
      #expect(await ask(model, "db", "backups").text.hasPrefix("No backup yet"))
      for (server, database) in [("mysql-8.4", "shop"), ("mysql-9.7", "shop"), ("x-1", "blog")] {
        let folder = Backups.folder(server: server, database: database, in: model.locations)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("abc".utf8).write(to: Backups.newFile(in: folder))
      }
      #expect(await ask(model, "db", "backups").text.split(separator: "\n").count == 3)
      let one = await ask(model, "db", "backups", "shop", "mysql-9.7").text
      #expect(one.hasPrefix("mysql-9.7\tshop\t") && one.hasSuffix(".sql.gz"), "\(one)")
      let none = await tell(model, "db", "backups", "nothing")
      #expect(none.status == 0 && none.text.contains("shop on mysql-8.4"), "\(none.text)")
      let rows = try await object(model, "db", "backups", "blog")["backups"] as? [[String: Any]]
      #expect(rows?.count == 1 && rows?.first?["bytes"] as? Int == 3)
    }
  }

  @Test(.enabled(if: CombinationTests.has(.valkey)))
  func whatHasANewerVersionIsToldAndNothingIsInstalled() async throws {
    try await withModel(
      ["valkey-9.0.1": "valkey"], ports: ["valkeyPort": 16205, "phpPort": 16100]
    ) { model, _, _ in
      let offered = try #require(model.updates.first?.version)
      let told = await ask(model, "updates").text
      #expect(told.hasPrefix("valkey\t9\t9.0.1\t\(offered)\n"), "\(told)")
      #expect(told.hasSuffix("Next: \(appName.lowercased()) update [name] [line]"), "\(told)")
      #expect(await tell(model, "updates").text.contains("The person updates them"))
      let rows = try await object(model, "updates")["updates"] as? [[String: String]]
      #expect(rows?.first?["offered"] == offered && rows?.count == 1)
      #expect(model.services.map(\.version) == ["9.0.1"])
      #expect(await ask(model, "features", "programs").text.contains("newer version (1)"))
    }
    try await withModel([:], ports: ["phpPort": 16100]) { model, _, _ in
      #expect(await ask(model, "updates").text == "Nothing to update.")
    }
  }

  @Test(.enabled(if: CombinationTests.has(.mailpit)))
  func theCaughtMailIsReadByCommand() async throws {
    try await withModel([:], ports: ["phpPort": 16100]) { model, _, _ in
      #expect(await ask(model, "mail", "list").text.contains("install mailpit"))
    }
    try await withModel(
      ["mailpit-1.35.1": "mailpit"], ports: ["mailpitPort": 16210, "phpPort": 16100]
    ) { model, root, _ in
      let stopped = await tell(model, "mail", "list")
      #expect(stopped.status == 1 && stopped.text.contains("Mailpit is stopped"), "\(stopped.text)")
      #expect(await ask(model, "start", "mailpit").status == 0)
      #expect(await ask(model, "mail", "list").text == "No mail was caught yet.")
      #expect(await ask(model, "mail", "show", "latest").status == 1)
      let send = { (to: String, subject: String) in
        let mail = root.appending(path: "mail.eml")
        try Data(
          """
          From: Shop <shop@example.test>\r\nTo: \(to)\r\nSubject: \(subject)\r
          Content-Type: text/html\r\n\r
          <p>Hello <a href="https://shop.local/reset/42">reset</a></p>\r

          """.utf8
        ).write(to: mail)
        _ = try Tool.run(
          "/usr/bin/curl",
          [
            "-sS", "-m", "10", "--url", "smtp://127.0.0.1:16210", "--mail-from",
            "shop@example.test", "--mail-rcpt", to, "--upload-file", mail.path,
          ])
      }
      try send("a+one@example.test", "First")
      try send("b@example.test", "Second")
      let all = await ask(model, "mail", "list").text.split(separator: "\n")
      #expect(all.count == 2 && all.first?.hasSuffix("\tb@example.test\tSecond") == true, "\(all)")
      let one = await ask(model, "mail", "list", "--to", "a+one@example.test").text
      #expect(one.hasSuffix("\ta+one@example.test\tFirst") && !one.contains("\n"), "\(one)")
      #expect(
        await ask(model, "mail", "list", "--to", "c@example.test").text.hasPrefix("No mail to"))
      let shown = await tell(model, "mail", "show", "latest", "--to", "a+one@example.test")
      #expect(shown.text.contains("subject\tFirst\n"), "\(shown.text)")
      #expect(shown.text.contains("https://shop.local/reset/42"), "\(shown.text)")
      let id = String(one.prefix { $0 != "\t" })
      let row = try await object(model, "mail", "show", id)["message"] as? [String: Any]
      #expect(row?["from"] as? String == "Shop <shop@example.test>")
      #expect(row?["to"] as? [String] == ["a+one@example.test"])
      let list = try await object(model, "mail", "list")
      #expect(list["total"] as? Int == 2 && (list["messages"] as? [Any])?.count == 2)
      #expect(
        await ask(model, "mail", "show", "nosuchid").text.hasPrefix("There is no caught mail"))
      #expect(await ask(model, "mail", "show", "../x").status == 64)
      let service = try #require(try await object(model, "status")["services"] as? [[String: Any]])
      #expect(service.first?["page"] as? String == "http://127.0.0.1:23210")
    }
  }

  @Test func aCancelledQuestionToThePersonCloses() async throws {
    try await withModel([:], ports: ["mysqlPort": 16240, "phpPort": 16100]) { model, _, _ in
      model.defaults.set(true, forKey: "agentsAllowed")
      model.defaults.set(true, forKey: "agentsMayInstall")
      var isAsked = false
      model.asksPerson = { _, _, _ in
        isAsked = true
        try? await Task.sleep(for: .seconds(60))
        return !Task.isCancelled
      }
      let begun = ContinuousClock.now
      let call = Task {
        await model.answer(
          ControlRequest(
            arguments: ["install", "mysql"], folder: "/", isAgent: true, call: "one"))
      }
      for _ in 0..<500 where !isAsked { try await Task.sleep(for: .milliseconds(10)) }
      for id in ["other", "one"] {
        let cancel = ControlRequest(
          arguments: [], folder: "/", isAgent: true, call: id, cancels: true)
        #expect(await model.answer(cancel).status == 0)
      }
      #expect([75, 77].contains(await call.value.status))
      #expect(ContinuousClock.now - begun < .seconds(30))
      #expect(model.openCalls.isEmpty && model.openQuestions.isEmpty && model.installing.isEmpty)
    }
  }

  @Test(.enabled(if: CombinationTests.has(.apache, .ruby)))
  func theCheckNamesTheMissingSQLiteFileAndGems() async throws {
    try await withModel(
      ["httpd-2.4.72": "httpd", "ruby-4.0.10": "ruby"], ports: Self.web
    ) { model, root, _ in
      let shop = try project(
        root, "wc-lite", ["artisan": "x", "index.html": "", ".env": "DB_CONNECTION=sqlite\n"])
      #expect(await ask(model, "site", "add", shop.path).status == 0)
      let file = shop.appending(path: "database/database.sqlite")
      let check = await ask(model, "site", "check", "wc-lite").text
      #expect(check.contains("touch \"\(file.path)\""), "\(check)")
      try FileManager.default.createDirectory(
        at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
      try Data().write(to: file)
      #expect(await !ask(model, "site", "check", "wc-lite").text.contains("touch"))

      let lock = """
        GEM
          remote: https://rubygems.org/
          specs:
            rack (3.2.1)
            json (2.0.0)
              rack (>= 1)
            tzinfo-data (1.2025.2)

        PLATFORMS
          arm64-darwin

        """
      let gems = try project(
        root, "wc-gems",
        [
          "Gemfile": "gem 'rack'\ngem \"tzinfo-data\", platforms: %i[ windows ]\n",
          "Gemfile.lock": lock, "index.html": "",
        ])
      #expect(await ask(model, "site", "add", gems.path).status == 0)
      let lacking = await ask(model, "site", "check", "wc-gems").text
      #expect(
        lacking.contains("Gems of Gemfile.lock are not installed: rack, json: "), "\(lacking)")
      for name in ["rack-3.2.1", "json-2.0.0-arm64-darwin"] {
        try FileManager.default.createDirectory(
          at: Launchers.gems(of: "4.0", in: model.locations).appending(path: "gems/\(name)"),
          withIntermediateDirectories: true)
      }
      #expect(await !ask(model, "site", "check", "wc-gems").text.contains("Gemfile.lock"))
      #expect(model.sites(using: .ruby, line: "4.0") == ["wc-gems.local"])
      #expect(model.sites(using: .ruby, line: "3.4") == [])
      #expect(model.sites(using: .java, line: "25") == nil)
    }
  }

  private static func isHarmless(_ text: String) -> Bool {
    text.unicodeScalars.allSatisfy {
      $0 == "\n" || $0 == "\t"
        || ![.control, .lineSeparator, .paragraphSeparator].contains($0.properties.generalCategory)
          && !$0.properties.isBidiControl
    }
  }

  @Test(.enabled(if: CombinationTests.has(.mailpit)))
  func aCaughtMailCannotForgeARowOrReachTheTerminal() async throws {
    try await withModel(
      ["mailpit-1.35.1": "mailpit"], ports: ["mailpitPort": 16210, "phpPort": 16100]
    ) { model, root, _ in
      #expect(await ask(model, "start", "mailpit").status == 0)
      let mail = root.appending(path: "mail.eml")
      let subject = "=?utf-8?q?x=1B=5D0=3Bpwn=07=0D=0Afake=09row=C2=9B31m=E2=80=AE=E2=80=A8end?="
      try Data(
        """
        From: =?utf-8?q?Shop=1B=5B31m=0D=0Aid=09forged?= <shop@example.test>\r
        To: =?utf-8?q?You=0D=0Aid=09forged?= <a@example.test>\r\nSubject: \(subject)\r
        Content-Type: text/plain; charset=utf-8\r\nContent-Transfer-Encoding: quoted-printable\r
        \r
        One=1B[31m red =C2=9B32m =E2=80=AEback=07\r\nTwo\r

        """.utf8
      ).write(to: mail)
      _ = try Tool.run(
        "/usr/bin/curl",
        [
          "-sS", "-m", "10", "--url", "smtp://127.0.0.1:16210", "--mail-from",
          "shop@example.test", "--mail-rcpt", "a@example.test", "--upload-file", mail.path,
        ])
      for reply in [await ask(model, "mail", "list"), await tell(model, "mail", "list")] {
        #expect(reply.text.split(whereSeparator: \.isNewline).count == 1, "\(reply.text)")
        #expect(reply.text.split(separator: "\t").count == 4, "\(reply.text)")
        #expect(Self.isHarmless(reply.text) && reply.text.contains("fake row"), "\(reply.text)")
      }
      for reply in [
        await ask(model, "mail", "show", "latest"), await tell(model, "mail", "show", "latest"),
      ] {
        let lines = reply.text.components(separatedBy: "\n")
        #expect(Self.isHarmless(reply.text), "\(reply.text)")
        #expect(lines.count { $0.hasPrefix("id\t") } == 1 && lines[7].isEmpty, "\(reply.text)")
        #expect(lines[8].hasPrefix("One") && lines[9] == "Two", "\(reply.text)")
      }
      let json = await ask(model, "mail", "show", "latest", "--json").text
      #expect(Self.isHarmless(json), "\(json)")
      let row = try await object(model, "mail", "show", "latest")["message"] as? [String: Any]
      #expect((row?["text"] as? String)?.hasPrefix("One\u{1B}[31m red \u{9B}32m \u{202E}") == true)
      #expect((row?["subject"] as? String)?.hasPrefix("x\u{1B}]0;pwn") == true, "\(row ?? [:])")
      let none = await ask(model, "mail", "list", "--to", "--json").text
      #expect(none == "No mail to --json was caught.", "\(none)")
    }
  }

  @Test(.enabled(if: CombinationTests.has(.apache)))
  func textFromOutsideTheAppIsHarmlessInEveryAnswer() async throws {
    try await withModel(["httpd-2.4.72": "httpd"], ports: Self.web) { model, root, _ in
      let bad = "a\u{1B}[31m\u{9B}1m\u{202E}\u{2028}\u{7F}z"
      let log = "storage/logs/laravel.log"
      let shop = try project(root, "wc-raw", ["index.html": "x"])
      try FileManager.default.createDirectory(
        at: shop.appending(path: "storage/logs"), withIntermediateDirectories: true)
      try Data("বাংলা \(bad)\nlast\n".utf8).write(to: shop.appending(path: log))
      let kept = shop.appending(path: ".git/worktrees/fix")
      try FileManager.default.createDirectory(at: kept, withIntermediateDirectories: true)
      let name = bad.replacing("\u{2028}", with: "")
      let tree = try project(root, "wc \(name)\ttree", ["index.html": "fix"])
      try Data("\(tree.path)/.git\n".utf8).write(to: kept.appending(path: "gitdir"))
      try Data("ref: refs/heads/fix-\(name)\tx\n".utf8).write(to: kept.appending(path: "HEAD"))
      #expect(await ask(model, "site", "add", shop.path).status == 0)

      let filtered = await ask(model, "logs", "wc-raw", "--filter", "বাংলা")
      let uncolored = filtered.text.replacing(/\u{1B}\[[0-9;]*m/, with: "")
      #expect(Self.isHarmless(uncolored) && uncolored.contains("বাংলা a"), "\(filtered)")
      #expect(await Self.isHarmless(tell(model, "logs", "wc-raw").text))
      let run = try #require(await ask(model, "logs", "wc-raw").run)
      let said = try Tool.run(run[0], Array(run.dropFirst()))
      let plain = said.replacing(/\u{1B}\[[0-9;]*m/, with: "")
      #expect(Self.isHarmless(plain) && plain.contains("বাংলা a\u{FFFD}1m"), "\(said)")
      #expect(said.contains("last\n"), "\(said)")

      let site = try #require(model.sites.first)
      let branch = try #require(model.branches(of: site).first)
      for words in [["status"], ["site", "info", "wc-raw"], ["site", "info", branch.address]] {
        let text = await model.answer(ControlRequest(arguments: words, folder: "/")).text
        #expect(Self.isHarmless(text) && text.contains("tree"), "\(text)")
        #expect(!text.contains("\ttree") && !text.contains("\tx\n"), "\(text)")
      }

      let access = model.locations.logs.appending(path: "site-wc-raw-access.log")
      let line = "::1 - - [25/Dec/2026:21:00:00 +0600] \"GET /\(bad)\tforged HTTP/1.1\" 200 5 900\n"
      try Data(line.utf8).write(to: access)
      let queries = await ask(model, "site", "queries", "wc-raw")
      #expect(queries.text.contains("[31m") && Self.isHarmless(queries.text), "\(queries.text)")
      #expect(!queries.text.contains("\tforged"), "\(queries.text)")

      let folder = Backups.folder(server: "mysql-8.4", database: bad, in: model.locations)
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      try Data("abc".utf8).write(to: Backups.newFile(in: folder))
      #expect(await Self.isHarmless(ask(model, "db", "backups").text))

      model.defaults.set(root.path, forKey: "projectsFolder")
      let nowhere = root.appending(path: "no \(name)").path
      let failed = await ask(model, "site", "clone", nowhere, "wc-new")
      #expect(failed.status == 1 && failed.text.contains("does not exist"), "\(failed.text)")
      #expect(Self.isHarmless(failed.text), "\(failed.text)")

      var asked = ""
      model.asksPerson = { question, detail, _ in
        asked = question + detail
        return false
      }
      _ = await tell(model, "site", "commands", "wc-raw", "add", "Job", "/bin/echo \u{202E}x")
      #expect(asked.contains("/bin/echo") && Self.isHarmless(asked), "\(asked)")
    }
  }

  @Test(.enabled(if: CombinationTests.has(.apache)))
  func aLogKeepsItsColorsInTerminalAndNothingElse() async throws {
    try await withModel(["httpd-2.4.72": "httpd"], ports: Self.web) { model, root, _ in
      let shop = try project(root, "wc-color", ["index.html": "x"])
      #expect(await ask(model, "site", "add", shop.path).status == 0)
      let log = model.locations.logs.appending(path: "site-wc-color-error.log")
      let color = "\u{1B}[1;31mবাংলা red"
      let bad = "\u{1B}]0;title\u{7} \u{1B}[2J \u{7} \u{9B}31m \u{1}m \u{1B}[?1m \u{1B}\u{1B}[m"
      let mended = "�]0;title� �[2J � �31m �m �[?1m �\u{1B}[m"
      try Data("plain\n\(color) \(bad)\n".utf8).write(to: log)

      let run = try #require(await ask(model, "logs", "wc-color").run)
      let printed = try Tool.run(run[0], Array(run.dropFirst()))
      #expect(printed == "plain\n\(color) \(mended)\n\u{1B}[0m\n", "\(printed.debugDescription)")
      let filtered = await ask(model, "logs", "wc-color", "--filter", "title").text
      #expect(filtered.hasSuffix("\n\(color) \(mended)\u{1B}[0m"), "\(filtered.debugDescription)")

      let told = await tell(model, "logs", "wc-color")
      let json = await ask(model, "logs", "wc-color", "--json")
      let narrow = await ask(model, "logs", "wc-color", "--filter", "title", "--json")
      for text in [told.text, told.json ?? "", json.text, json.json ?? "", narrow.text] {
        #expect(Self.isHarmless(text), "\(text.debugDescription)")
      }
      #expect(told.run == nil && told.text.contains("�[1;31mবাংলা red"), "\(told.text)")

      let follow = try #require(await ask(model, "logs", "wc-color", "-f").run)
      let (process, output) = (Process(), Pipe())
      process.executableURL = URL(filePath: follow[0])
      process.arguments = Array(follow.dropFirst())
      process.standardOutput = output
      try process.run()
      defer { if process.isRunning { process.terminate() } }
      var shown = Data()
      while shown.range(of: Data("\u{1B}[m\n".utf8)) == nil {
        let more = output.fileHandleForReading.availableData
        try #require(!more.isEmpty)
        shown += more
      }
      #expect(!String(decoding: shown, as: UTF8.self).contains("[0m"))
      let group = process.processIdentifier
      try #require(getpgid(group) == group)
      kill(-group, SIGINT)
      shown += try output.fileHandleForReading.readToEnd() ?? Data()
      let followed = String(decoding: shown, as: UTF8.self)
      #expect(followed.contains(printed.dropLast(5)), "\(followed.debugDescription)")
      #expect(followed.hasSuffix("\n\u{1B}[0m\n"), "\(followed.debugDescription)")

      try Data("plain\n".utf8).write(to: log)
      #expect(try Tool.run(run[0], Array(run.dropFirst())) == "plain\n")
      #expect(await ask(model, "logs", "wc-color", "--filter", "plain").text.hasSuffix("\nplain"))
    }
  }

  @Test(.enabled(if: CombinationTests.has(.apache)))
  func whatFollowsAnOptionIsItsValueWhateverItLooksLike() async throws {
    try await withModel(["httpd-2.4.72": "httpd"], ports: Self.web) { model, root, _ in
      let shop = try project(root, "wc-flag", ["index.html": "x"])
      #expect(await ask(model, "site", "add", shop.path).status == 0)
      let log = model.locations.logs.appending(path: "site-wc-flag-error.log")
      try Data("told --json\ntold --lines\ntold --filter\n".utf8).write(to: log)
      for word in ["--json", "--lines", "--filter"] {
        for words in [
          ["logs", "--filter", word, "wc-flag"],
          ["logs", "--filter", word, "--lines", "9", "wc-flag"],
        ] {
          let found = await model.answer(ControlRequest(arguments: words, folder: "/"))
          #expect(found.status == 0 && found.text.hasPrefix("==> "), "\(words): \(found.text)")
          #expect(found.text.hasSuffix("told \(word)"), "\(words): \(found.text)")
        }
      }
      model.defaults.set(root.path, forKey: "projectsFolder")
      for option in ["--version", "--php", "--database"] {
        let made = await ask(model, "site", "new", "static", "wc-made", option, "--help")
        #expect(![0].contains(made.status), "\(option): \(made.text)")
      }
      #expect(model.sites.map(\.name) == ["wc-flag"])
    }
  }

  @Test(.enabled(if: CombinationTests.has(.apache)))
  func anEmptyPublicFolderIsRefusedAndNoRowIsEmpty() async throws {
    try await withModel(["httpd-2.4.72": "httpd"], ports: Self.web) { model, root, _ in
      let shop = try project(root, "wc-empty", ["index.html": "x"])
      try FileManager.default.createDirectory(
        at: shop.appending(path: "public"), withIntermediateDirectories: true)
      #expect(await ask(model, "site", "add", shop.path).status == 0)
      #expect(await ask(model, "site", "web-root", "wc-empty", "public").status == 0)
      #expect(await ask(model, "site", "addresses", "wc-empty", "api.wc-empty").status == 0)
      for (word, now) in [("web-root", "public"), ("addresses", "api.wc-empty.local")] {
        for entry in ["", " "] {
          let refused = await ask(model, "site", word, "wc-empty", entry)
          #expect(refused.status == 64 && refused.text.contains("none"), "\(word): \(refused)")
          #expect(await tell(model, "site", word, "wc-empty", entry).status == 64)
        }
        #expect(await ask(model, "site", word, "wc-empty").text == now)
      }
      await model.change("wc-empty") { $0.webRoot = "" }
      let info = await ask(model, "site", "info", "wc-empty").text
      #expect(info.contains("web root\t-\n"), "\(info)")
      #expect(!info.components(separatedBy: "\n").contains { $0.hasSuffix("\t") }, "\(info)")
      #expect(Site(name: "x", folder: shop, webRoot: "").webRoot == nil)
    }
  }

  @Test(.enabled(if: CombinationTests.has(.apache, .php, .mailpit, .adminer)))
  func anAddressThatSomethingElseAnswersIsRefused() async throws {
    try await withModel(
      [
        "httpd-2.4.72": "httpd", "php-8.5.14": "php", "mailpit-1.35.1": "mailpit",
        "adminer-6.3.3": "adminer",
      ], ports: Self.web.merging(["mailpitPort": 16210]) { $1 }
    ) { model, root, _ in
      for name in ["wc-one", "wc-two"] {
        let folder = try project(root, name, ["index.html": "x"])
        let tree = try project(root, "\(name)-copy", ["index.html": "fix"])
        let kept = folder.appending(path: ".git/worktrees/fix")
        try FileManager.default.createDirectory(at: kept, withIntermediateDirectories: true)
        try Data("\(tree.path)/.git\n".utf8).write(to: kept.appending(path: "gitdir"))
        try Data("ref: refs/heads/fix/login\n".utf8).write(to: kept.appending(path: "HEAD"))
        #expect(await ask(model, "site", "add", folder.path).status == 0)
      }
      #expect(await ask(model, "site", "addresses", "wc-two", "more.wc-two").status == 0)
      await model.setNames(["db.wc.local"], of: .adminer)
      #expect(model.toolFailure == nil && model.toolNames["adminer"] == ["db.wc.local"])
      let answered = [
        "wc-two.local", "more.wc-two.local", "fix-login.wc-two.local", "fix-login.wc-one.local",
        "fix-login-wc-two.local", "adminer.local", "mailpit.local", "pgweb.local",
        "phpmyadmin.local", "phpcacheadmin.local", "db.wc.local", "\(AppModel.startName).local",
        "no-site-here.local",
      ]
      for address in answered {
        let refused = await ask(model, "site", "addresses", "wc-one", "free.wc-one,\(address)")
        #expect(refused.status == 1 && refused.text.contains(address), "\(refused.text)")
      }
      #expect(model.sites.first?.extraNames == [])
      for address in answered + ["wc-one.local"] where address != "phpmyadmin.local" {
        await model.setNames([address], of: .phpMyAdmin)
        #expect(model.toolFailure?.contains(address) == true, "\(address)")
      }
      #expect(model.toolNames["phpmyadmin"] == [])
      await model.setNames(["db.wc.local", "sql.wc.local"], of: .adminer)
      #expect(model.toolFailure == nil, "\(model.toolFailure ?? "")")

      #expect(await ask(model, "site", "addresses", "wc-one", "api.wc-one").status == 0)
      let kept = root.appending(path: "wc-one/.git/worktrees/fix/HEAD")
      try Data("ref: refs/heads/api\n".utf8).write(to: kept)
      #expect(await ask(model, "site", "name", "wc-one", "One").status == 0)
      #expect(model.sites.first?.extraNames == ["api.wc-one.local"])
    }
  }

  @Test(.enabled(if: CombinationTests.has(.php)))
  func aLimitNamesTheOwnLineThatWinsOverIt() async throws {
    try await withModel(["php-8.5.14": "php"], ports: ["phpPort": 16100]) { model, _, _ in
      let line = try #require(model.phpLines.first)
      #expect(await ask(model, "php", "limits").text.hasSuffix("errors\ton"))
      let file = model.extraSettings(ofPHP: line)
      let own =
        "; mine\n;memory_limit = 9M\nmax_execution_time = 120\nmax_execution_time=77 ; slow\n"
      try Data(own.utf8).write(to: file)
      let set = await ask(model, "php", "limits", "longest-request", "30")
      #expect(set.status == 0 && set.text.contains("longest-request\t30 s\n"), "\(set.text)")
      #expect(set.text.contains("PHP \(line)") && set.text.contains("max_execution_time=77"))
      #expect(set.text.contains("line 4 of \(file.path)"), "\(set.text)")
      #expect(!set.text.contains("9M") && !set.text.contains("line 3 of"), "\(set.text)")
      #expect(
        set.text.contains("\(appName.lowercased()) php ini \(line) max_execution_time 30"),
        "\(set.text)")
      let agent = await tell(model, "php", "limits").text
      #expect(agent.contains("php_settings {\"key\": \"max_execution_time\""), "\(agent)")
      let row = try await object(model, "php", "limits")
      let lines = try #require(row["ownLines"] as? [[String: Any]])
      #expect(lines.count == 1 && lines.first?["key"] as? String == "max_execution_time")
      #expect(lines.first?["number"] as? Int == 4 && lines.first?["file"] as? String == file.path)
      #expect(try String(contentsOf: file, encoding: .utf8) == own)
      let next = await ask(model, "php", "ini", line, "max_execution_time", "30")
      #expect(next.status == 0 && model.phpOptions.longestRequestSeconds == 30)
      #expect(await !ask(model, "php", "limits").text.contains("wins"))
    }
  }

  @Test(.enabled(if: CombinationTests.has(.apache, .nginx)))
  func anUpdateAskedWhileTheAppOpensLeavesTheSitesRunning() async throws {
    try await withModel(
      ["httpd-2.4.72": "httpd", "nginx-1.29.0": "nginx"],
      ports: ["httpdPort": 16200, "httpsPort": 16201, "nginx-1_29Port": 16202, "phpPort": 16100]
    ) { model, root, defaults in
      let shop = try project(root, "wc-open", ["index.html": "it works"])
      var site = Site(name: "wc-open", folder: shop)
      site.server = "nginx"
      #expect(await model.addSite(site))
      await model.stopAll()

      let bash = URL(filePath: "/bin/bash")
      let link = Process()
      (link.executableURL, link.arguments) = (
        bash, ["-c", "trap '' TERM; for i in 1 2 3 4 5 6; do sleep 1; done"]
      )
      try link.run()
      defer { if link.isRunning { kill(link.processIdentifier, SIGKILL) } }
      try await Task.sleep(for: .milliseconds(300))
      try Data("\(link.processIdentifier)".utf8).write(
        to: root.appending(path: "run/public-link-wc.pid"))
      let opened = AppModel(
        defaults: defaults, dataRoot: root, catalogFolder: CombinationTests.catalogFolder)
      opened.tunnelProgram = bash
      #expect(await opened.installUpdates(of: "nginx").count == 1)
      for _ in 0..<150 where opened.status(of: site).level != .running {
        try await Task.sleep(for: .milliseconds(100))
      }
      #expect(await running(opened.webService), "\(opened.webService?.status ?? "")")
      #expect(opened.status(of: site).level == .running, "\(opened.status(of: site).text)")
      let nginx = opened.services.filter { $0.kind == .nginx }
      #expect(nginx.map(\.id) == ["nginx-1.30"])
      #expect(await running(nginx.first), "\(nginx.first?.status ?? "")")
      await opened.stopAll()
    }
  }

  @Test(.enabled(if: CombinationTests.has(.apache, .mysql)))
  func aWebServerReplacedWhileASiteStartsServesTheSite() async throws {
    try await withModel(
      ["httpd-2.4.72": "httpd", "mysql-8.4.11": "mysql"],
      ports: Self.web.merging(["mysqlPort": 16240]) { $1 }
    ) { model, root, _ in
      let shop = try project(root, "wc-late", ["index.html": "it works"])
      var site = Site(name: "wc-late", folder: shop)
      site.uses = ["mysql-8.4"]
      #expect(await model.addSite(site, starting: false))
      #expect(await ask(model, "start", "httpd").status == 0)
      let start = Task { await model.start(site) }
      let mysql = try #require(model.services.first { $0.kind == .mysql })
      for _ in 0..<200 where !mysql.isChanging {
        try await Task.sleep(for: .milliseconds(5))
      }
      let moved = await ask(model, "set", "httpd", "https-port", "16203")
      #expect(moved.status == 0 && model.startingSites == ["wc-late"], "\(moved.text)")
      #expect(await start.value)
      let web = try #require(model.webService)
      #expect(await running(web) && model.status(of: site).level == .running, "\(web.status)")
      let kept = root.appending(path: "run/apache.pid")
      let pid = try String(contentsOf: kept, encoding: .utf8)
      #expect(web.state == .running(pid: Int32(pid) ?? 0) && somethingListens(on: 16203))
    }
  }
}
