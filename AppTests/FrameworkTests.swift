import AppKit
import Core
import SwiftUI
import Testing

@testable import App

@MainActor @Suite(.serialized) struct FrameworkTests {
  nonisolated static let built = Locations(root: AppTests.dataRoot)
  nonisolated static let downloads = AppTests.dataRoot.appending(path: "frameworks")
  nonisolated static let hasGo =
    built.installed("httpd") != nil
    && (try? FileManager.default.contentsOfDirectory(atPath: AppTests.catalogFolder.path))?
      .contains { $0.hasPrefix("go-") && $0.hasSuffix(".json") } == true

  nonisolated func ask(_ arguments: [String], of tool: String = "/usr/bin/curl") async -> String {
    await Task.detached {
      let process = Process()
      let output = Pipe()
      process.executableURL = URL(filePath: tool)
      process.arguments =
        (tool == "/usr/bin/curl" ? ["--silent", "--max-time", "10"] : []) + arguments
      process.standardOutput = output
      process.standardError = FileHandle.nullDevice
      guard (try? process.run()) != nil else { return "" }
      let data = output.fileHandleForReading.readDataToEndOfFile()
      process.waitUntilExit()
      return String(decoding: data, as: UTF8.self)
    }.value
  }

  func withModel(
    holding names: [String], http: Int, _ body: (AppModel, URL) async throws -> Void
  ) async throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appending(path: "f w \(UUID().uuidString.prefix(8))")
    let suite = "app-tests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer {
      defaults.removePersistentDomain(forName: suite)
      try? files.removeItem(at: root)
    }
    try files.createDirectory(
      at: root.appending(path: "programs"), withIntermediateDirectories: true)
    for name in names {
      let program = try #require(Self.built.installed(name))
      try files.copyItem(
        at: program.directory,
        to: root.appending(path: "programs/\(program.directory.lastPathComponent)"))
    }
    let ports = ["httpdPort", "httpsPort", "phpPort", "postgresqlPort", "nginxPort"]
    for (index, key) in ports.enumerated() { defaults.set(http + index, forKey: key) }
    let model = AppModel(defaults: defaults, dataRoot: root, catalogFolder: AppTests.catalogFolder)
    do { try await body(model, root) } catch { Issue.record(error) }
    await model.stopAll()
  }

  func reach(_ name: String, _ root: URL, _ port: Int) -> [String] {
    [
      "--cacert", root.appending(path: "certs/authority.pem").path, "--resolve",
      "\(name).local:\(port):127.0.0.1",
    ]
  }

  func page(
    of name: String, in root: URL, port: Int, holding words: String, within seconds: Int
  ) async -> String {
    var said = ""
    for _ in 0..<seconds where !said.contains(words) {
      said = await ask(reach(name, root, port) + ["https://\(name).local:\(port)/"])
      if !said.contains(words) { try? await Task.sleep(for: .seconds(1)) }
    }
    return said
  }

  @Test(.enabled(if: hasGo))
  func aGoSiteIsMadeAfterGoIsInstalledAndAnswers() async throws {
    try await withModel(holding: ["httpd"], http: 16870) { model, root in
      let needs = model.needs(of: .go)
      #expect(needs.offers.map(\.kind) == [.go] && needs.missing.isEmpty)
      #expect(model.needs(of: .laravel).offers.map(\.kind.id) == ["php", "composer"])
      #expect(model.needs(of: .laravelRust).offers.map(\.kind.id) == ["rust", "node", "laravel"])
      let pictures = AppTests()
      let found = root.appending(path: "found")
      try FileManager.default.createDirectory(
        at: found.appending(path: "bin"), withIntermediateDirectories: true)
      try Data().write(to: found.appending(path: "bin/rails"))
      model.developerTools = false
      for (name, sheet) in [
        ("new-site-found", NewSiteSheet(model: model, folder: found)),
        ("new-site-project", NewSiteSheet(model: model, from: .template, template: .go)),
        ("new-site-other", NewSiteSheet(model: model, from: .template, template: nil)),
        ("new-site-laravel", NewSiteSheet(model: model, from: .template, template: .laravelGo)),
        ("new-site-rust", NewSiteSheet(model: model, from: .template, template: .rust)),
      ] {
        try await pictures.snapshot(sheet, named: name, width: 560, height: 700)
      }

      let parent = root.appending(path: "made")
      let made = await model.createSite(
        named: "apptest-go", from: .template(.go, version: nil), in: parent, php: nil,
        server: nil, newDatabaseOn: nil)
      #expect(made, "\(model.siteFailure ?? "")")
      #expect(model.needs(of: .go).offers.isEmpty && model.siteWork == nil)
      let site = try #require(model.sites.first)
      #expect(site.commands?.map(\.command) == ["go run ."] && site.php == nil)
      #expect(site.proxy != nil && site.environment == site.proxy.map { ["PORT": "\($0)"] })
      let said = await page(
        of: "apptest-go", in: root, port: 16871, holding: "It works", within: 90)
      #expect(said == "It works. Go is serving this page.\n")
      await model.removeSite(site)
    }
  }

  @Test(.enabled(if: built.installed("httpd") != nil && built.installed("nginx") != nil))
  func aStaticSiteIsMadeWithNoLanguageAndAnswersOnApacheAndOnNginx() async throws {
    try await withModel(holding: ["httpd", "nginx"], http: 16810) { model, root in
      let needs = model.needs(of: .html)
      #expect(needs.offers.isEmpty && needs.missing.isEmpty && model.phpLines.isEmpty)
      try await AppTests().snapshot(
        NewSiteSheet(model: model, from: .template, template: .html), named: "new-site-static",
        width: 560, height: 700)
      for server in [nil, "nginx"] {
        let name = "apptest-static-\(server ?? "apache")"
        let made = await model.createSite(
          named: name, from: .template(.html, version: nil), in: root.appending(path: "made"),
          php: nil, server: server, newDatabaseOn: nil)
        #expect(made && model.siteFailure == nil, "\(model.siteFailure ?? "")")
        let site = try #require(model.sites.first { $0.name == name })
        #expect(site.php == nil && site.proxy == nil && site.commands == nil)
        #expect(site.webRoot == nil && site.server == server && site.mark == "html5")
        let said = await page(of: name, in: root, port: 16811, holding: "It works", within: 60)
        #expect(said.contains("<title>\(name)</title>") && said.contains("It works."), "\(said)")
      }
      let direct = await ask([
        "--header", "Host: apptest-static-nginx.local", "http://127.0.0.1:16814/",
      ])
      #expect(direct.contains("<title>apptest-static-nginx</title>"), "nginx itself: \(direct)")
    }
  }

  @Test(.enabled(if: built.installed("httpd") != nil && built.installed("nginx") != nil))
  func theCommandMakesANewProjectAsTheSheetDoes() async throws {
    try await withModel(holding: ["httpd", "nginx"], http: 16820) { model, root in
      func ask(_ words: String..., isAgent: Bool = false) async -> ControlReply {
        await model.answer(
          ControlRequest(arguments: ["site", "new"] + words, folder: "/", isAgent: isAgent))
      }
      let alone = await ask()
      #expect(alone.status == 0 && alone.text.contains("Frameworks: laravel, symfony, wordpress"))
      #expect(alone.text.contains(" static, ") && alone.text.contains("laravel-rust"))
      #expect(await ask("nothing", "apptest-new").status == 64)
      #expect(await ask("static").status == 64)
      #expect(await ask("static", "Not A Name").status == 1)
      let unset = await ask("static", "apptest-new")
      #expect(unset.status == 1 && unset.text.hasPrefix("Choose the projects folder first"))

      let projects = root.appending(path: "projects")
      model.defaults.set(projects.path, forKey: "projectsFolder")
      #expect(await ask("go", "apptest-new", "--nginx").text.contains("leave out --nginx"))
      #expect(await ask("static", "apptest-new", "--apache", "--nginx").status == 64)
      #expect(await ask("static", "apptest-new", "--database", "mysql").status == 1)
      for (words, reason) in [
        (["go", "apptest-new", "--version", "1.27"], "leave out --version"),
        (["vite", "apptest-new", "--version", "Angular"], "has these kinds: React, Vue"),
        (["laravel", "apptest-new", "--version", "newest"], "is a number, such as 12"),
        (["go", "apptest-new", "--php", "8.4"], "does not run on PHP: leave out --php"),
      ] {
        let refused = await model.answer(
          ControlRequest(arguments: ["site", "new"] + words, folder: "/"))
        #expect(refused.status == 64 && refused.text.contains(reason), "\(refused.text)")
      }
      #expect(await ask("php", "apptest-new", "--php", "5.6").text.hasPrefix("PHP "))
      #expect(model.sites.isEmpty && !FileManager.default.fileExists(atPath: projects.path))

      let made = await ask("static", "apptest-new", "--database", "none")
      let folder = projects.appending(path: "apptest-new")
      #expect(made.status == 0, "\(made.text)")
      #expect(made.text == "https://apptest-new.local:16821\n\(folder.path)")
      var site = try #require(model.sites.first { $0.name == "apptest-new" })
      #expect(site.server == nil && site.php == nil && site.mark == "html5")
      let said = await page(
        of: "apptest-new", in: root, port: 16821, holding: "It works", within: 60)
      #expect(said.contains("<title>apptest-new</title>"), "\(said)")
      let again = await ask("static", "apptest-new")
      #expect(again.status == 1 && again.text == "\(folder.path) already exists.")

      model.defaults.set("nginx", forKey: "newSiteServer")
      #expect(await ask("static", "apptest-new-b").status == 0)
      site = try #require(model.sites.first { $0.name == "apptest-new-b" })
      #expect(site.server == "nginx")
      #expect(await ask("static", "apptest-new-c", "--apache").status == 0)
      site = try #require(model.sites.first { $0.name == "apptest-new-c" })
      #expect(site.server == nil)

      #expect(await ask("static", "apptest-new-d", isAgent: true).status == 77)
      model.defaults.set(true, forKey: "agentsAllowed")
      model.defaults.set(false, forKey: "agentsMayCreate")
      let refused = await ask("static", "apptest-new-d", isAgent: true)
      #expect(refused.status == 77 && refused.text.hasPrefix("Creating sites and databases"))
      model.defaults.set(true, forKey: "agentsMayCreate")
      var asked: [String] = []
      model.asksPerson = { question, _, _ in
        asked.append(question)
        return false
      }
      let needy = try #require(SiteTemplate.allCases.first { !model.needs(of: $0).offers.isEmpty })
      let closed = await ask(needy.word, "apptest-new-d", isAgent: true)
      #expect(closed.status == 77 && closed.text.contains("installing is switched off"))
      model.defaults.set(true, forKey: "agentsMayInstall")
      let unwanted = await ask(needy.word, "apptest-new-d", isAgent: true)
      #expect(unwanted.status == 77 && unwanted.text == "The person at this Mac said no.")
      #expect(asked.count == 1 && asked[0].hasPrefix("An AI agent asks to install "))
      #expect(await ask("static", "apptest-new-d", "--nginx", isAgent: true).status == 0)
      site = try #require(model.sites.first { $0.name == "apptest-new-d" })
      #expect(site.server == "nginx" && asked.count == 1 && model.sites.count == 4)
    }
  }

  @Test(.enabled(if: FileManager.default.fileExists(atPath: downloads.path)))
  func theFrameworksThatDownloadAreMadeAndAnswer() async throws {
    let files = FileManager.default
    let home = files.temporaryDirectory.appending(path: "fh-\(UUID().uuidString.prefix(8))")
    try files.createDirectory(at: home, withIntermediateDirectories: true)
    let earlier = NSHomeDirectory()
    setenv("HOME", home.path, 1)
    defer {
      setenv("HOME", earlier, 1)
      try? files.removeItem(at: home)
    }
    let held = [
      "httpd", "node", "python", "rust", "erlang", "elixir", "dotnet", "deno", "go", "laravel",
      "postgresql",
    ]
    try await withModel(holding: held, http: 16880) { model, root in
      let wanted: [(SiteTemplate, String, Bool)] = [
        (.rust, "It works. Rust and Axum are serving this page.", false),
        (.django, "The install worked successfully", false),
        (.django, "The install worked successfully", true), (.next, "/_next/", false),
        (.vite, "/src/main.tsx", false), (.phoenix, "Phoenix Framework", false),
        (.phoenix, "Phoenix Framework", true), (.aspnet, "Hello World!", false),
        (.deno, "Home page", false), (.laravelGo, "/build/assets/", true),
        (.laravelRust, "/build/assets/", false),
      ]
      let postgres = model.databaseServers.first { $0.kind == .postgresql }
      try await AppTests().snapshot(
        NewSiteSheet(model: model, from: .template, template: .laravelRust),
        named: "new-site-laravel-database", width: 560, height: 700)
      try await AppTests().snapshot(
        NewSiteSheet(model: model, from: .template, template: .django),
        named: "new-site-django-database", width: 560, height: 700)
      let asked = (try? String(contentsOf: Self.downloads, encoding: .utf8))?
        .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      for (template, words, withDatabase) in wanted
      where asked == "1" || asked == template.rawValue.lowercased() {
        let inPostgreSQL = withDatabase && template.family == template
        let name = "apptest-\(template.mark)" + (inPostgreSQL ? "-pg" : "")
        let made = await model.createSite(
          named: name, from: .template(template, version: nil),
          in: root.appending(path: "made"), php: nil, server: nil,
          newDatabaseOn: withDatabase ? postgres : nil)
        #expect(
          made && model.siteFailure == nil, "\(template.rawValue): \(model.siteFailure ?? "")")
        guard made else { continue }
        let said = await page(of: name, in: root, port: 16881, holding: words, within: 420)
        let site = try #require(model.sites.first { $0.name == name })
        let log = site.commands?.first.map {
          root.appending(path: "logs/\(WebServer.commandID(site, $0)).log")
        }
        let printed = log.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        #expect(
          said.contains(words),
          "\(template.rawValue): \(said.prefix(200)) \(printed.suffix(1200))")
        #expect(site.advice == nil && site.mark == template.mark, "\(template.rawValue)")
        let built = Set(Maintenance.buildFolders(in: site.folder).map(\.title))
        let left: [SiteTemplate: Set<String>] = [
          .rust: ["target"], .django: [".venv"], .next: ["node_modules", ".next"],
          .vite: ["node_modules"], .phoenix: ["_build", "deps"], .laravelGo: ["node_modules"],
          .laravelRust: ["node_modules"],
        ]
        #expect(left[template, default: []].isSubset(of: built), "\(template.rawValue): \(built)")
        let there = reach(name, root, 16881)
        let origin = "https://\(name).local:16881"
        if template == .vite {
          let status = await ask(
            there + ["-o", "/dev/null", "-w", "%{http_code}", "\(origin)/src/main.tsx"])
          #expect(status == "200", "a development file of Vite")
        }
        if template == .next, let file = said.firstMatch(of: /\/_next\/[^"]+\.js/)?.output {
          let status = await ask(
            there + [
              "-o", "/dev/null", "-w", "%{http_code}", "-H", "Origin: \(origin)", "-H",
              "Sec-Fetch-Site: same-origin", "-H", "Referer: \(origin)/", origin + file,
            ])
          #expect(status == "200", "a development file of Next.js")
        }
        if template == .django {
          let jar = home.appending(path: "jar").path
          _ = await ask(there + ["-c", jar, "-o", "/dev/null", "\(origin)/admin/login/"])
          let token =
            (try? String(contentsOfFile: jar, encoding: .utf8))?.split(separator: "\n")
            .first { $0.contains("csrftoken") }?.split(separator: "\t").last ?? ""
          let status = await ask(
            there + [
              "-b", jar, "-o", "/dev/null", "-w", "%{http_code}", "-H", "Origin: \(origin)",
              "-d", "csrfmiddlewaretoken=\(token)&username=a&password=b",
              "\(origin)/admin/login/",
            ])
          #expect(!token.isEmpty && status != "403", "a form sent to Django: \(status)")
        }
        #expect((site.database != nil) == withDatabase, "\(template.rawValue)")
        if inPostgreSQL, let psql = Self.built.installed("postgresql")?.directory {
          let table = template == .django ? "django_migrations" : "schema_migrations"
          let found = await ask(
            [
              "-h", "127.0.0.1", "-p", "16883", "-U", "postgres", "-d",
              "apptest_\(template.mark)_pg", "-Atc", "select to_regclass('\(table)') is not null",
            ], of: psql.appending(path: "bin/psql").path)
          #expect(found.contains("t"), "\(template.rawValue) reached its database: \(found)")
          let written = try String(
            contentsOf: site.folder.appending(
              path: template == .django ? "config/settings.py" : "config/dev.exs"),
            encoding: .utf8)
          #expect(written.contains("16883"), "\(template.rawValue)")
          #expect(!files.fileExists(atPath: site.folder.appending(path: "db.sqlite3").path))
        }
        await model.stop(site)
        if template.family == .laravel, let port = site.proxy {
          #expect(site.commands?.map(\.name) == ["Server", "Queue", "Assets"])
          #expect((site.database != nil) == (template == .laravelGo))
          let env = try String(contentsOf: site.folder.appending(path: ".env"), encoding: .utf8)
          #expect(env.contains("APP_URL=\(origin)\n"), "\(template.rawValue)")
          #expect(
            env.contains(
              template == .laravelGo
                ? "DATABASE_URL=postgresql://postgres@127.0.0.1:16883/apptest_laravelgo\n"
                : "\nSESSION_DRIVER=cookie\n"), "\(template.rawValue)")
          #expect(template == .laravelGo || env.contains("\nDATABASE_URL=\n"))
          let left = await ask([
            "-o", "/dev/null", "-w", "%{http_code}", "http://127.0.0.1:\(port)/up",
          ])
          #expect(left == "000", "\(template.rawValue) left a server behind: \(left)")
        }
      }
    }
  }
}
