import Foundation
import Testing

@testable import Core

@Suite struct SiteMarkTests {
  @Test func aSiteIsMarkedByWhatItsFolderHolds() throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appending(path: "c m \(UUID().uuidString.prefix(8))")
    defer { try? files.removeItem(at: root) }
    let site = { (name: String, php: String?, webRoot: String?, holds: [String]) -> Site in
      let folder = root.appending(path: name)
      for file in holds {
        let place = folder.appending(path: file)
        try files.createDirectory(
          at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: place)
      }
      try files.createDirectory(at: folder, withIntermediateDirectories: true)
      return Site(name: name, folder: folder, webRoot: webRoot, php: php)
    }
    #expect(try site("plain", nil, nil, ["index.html"]).mark == "html5")
    #expect(try site("built", nil, "public", ["package.json", "public/index.html"]).mark == "node")
    #expect(try site("hello", "8.5", nil, ["index.php", "package.json"]).mark == "php")
    #expect(try site("shop", "8.5", "public", ["artisan", "composer.json"]).mark == "laravel")
    #expect(try site("cms", "8.5", "public", ["artisan", "please"]).mark == "statamic")
    #expect(try site("blog", "8.4", nil, ["wp-load.php", "index.php"]).mark == "wordpress")
    #expect(try site("portal", "8.4", "web", ["web/core/lib/Drupal.php"]).mark == "drupal")
    #expect(try site("api", nil, nil, ["Cargo.toml", "index.html"]).mark == "rust")
    #expect(try site("tool", nil, nil, ["go.mod"]).mark == "go")
    #expect(try site("chat", nil, nil, ["mix.exs"]).mark == "elixir")
    #expect(try site("front", nil, nil, ["vite.config.ts", "package.json"]).mark == "vite")
    #expect(try site("mixed", "8.5", nil, ["vite.config.js", "index.php"]).mark == "php")
    #expect(try site("desk", nil, nil, ["desk.csproj", "Program.cs"]).mark == "dotnet")
    #expect(try site("edge", nil, nil, ["deno.json", "main.ts"]).mark == "deno")
    let live = try site("live", nil, nil, ["mix.exs"])
    try Data("defp deps do [{:phoenix, \"~> 1.8\"}] end".utf8).write(
      to: live.folder.appending(path: "mix.exs"))
    #expect(live.mark == "phoenix" && live.framework?.start == "mix phx.server")
    let swift = try site("swift", nil, nil, ["go.mod", "package.json"])
    try Data("require go.laravel.com v0.4.0".utf8).write(
      to: swift.folder.appending(path: "go.mod"))
    #expect(swift.mark == "laravelgo" && swift.framework?.name == SiteTemplate.laravelGo.rawValue)
    #expect(swift.framework?.more.map(\.name) == ["Queue", "Assets"])
    let iron = try site("iron", nil, nil, ["Cargo.toml", "package.json"])
    try Data("laravel-rust = { version = \"0.4\" }".utf8).write(
      to: iron.folder.appending(path: "Cargo.toml"))
    #expect(iron.mark == "laravelrust")
    #expect(iron.framework?.start == "env SERVER_PORT=$PORT npm run dev:server")
    #expect(SiteTemplate.laravelRust.family == .laravel && SiteTemplate.go.family == .go)
    #expect(SiteTemplate.laravelGo.needs == ["go", "node", "laravel"])

    let env = swift.folder.appending(path: ".env")
    let old = "postgres://postgres@127.0.0.1/laravel"
    let new = "postgresql://me@127.0.0.1:1/swift"
    let made =
      "APP_URL=http://localhost:8000\nDATABASE_URL=\(old)\nSESSION_DRIVER=database\n"
      + "CACHE_STORE=database\nQUEUE_CONNECTION=database\nDB_QUEUE_CONNECTION=\nAPP_KEY=k\n"
    try Data(made.utf8).write(to: env)
    try SiteSource.configureLaravel(swift.folder, address: "https://swift.local", database: new)
    #expect(
      try String(contentsOf: env, encoding: .utf8)
        == made.replacing("http://localhost:8000", with: "https://swift.local")
        .replacing(old, with: new))
    try SiteSource.configureLaravel(swift.folder, address: "https://swift.local", database: nil)
    let kept = try String(contentsOf: env, encoding: .utf8)
    #expect(
      kept.contains("DATABASE_URL=\nSESSION_DRIVER=cookie\nCACHE_STORE=memory\n")
        && kept.contains("\nQUEUE_CONNECTION=sync\nDB_QUEUE_CONNECTION=\nAPP_KEY=k"))
  }

  @Test func aFoundDenoOrDotNetProjectIsStartedAsItSays() throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appending(path: "d n \(UUID().uuidString.prefix(8))")
    defer { try? files.removeItem(at: root) }
    let start = { (name: String, texts: [String: String]) in
      for (path, text) in texts {
        let place = root.appending(path: "\(name)/\(path)")
        try files.createDirectory(
          at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: place)
      }
      let site = Site(name: name, folder: root.appending(path: name))
      #expect(SiteCommand(name: "Server", command: site.framework?.start ?? "x").problem == nil)
      return site.framework?.start
    }
    let flags = "--host 127.0.0.1 --port $PORT"
    #expect(
      try start("plain", ["deno.json": "{}", "server.ts": ""])
        == "deno serve --watch -R \(flags) server.ts")
    #expect(
      try start("task", ["deno.json": #"{"tasks":{"dev":"deno run -A --watch main.ts"}}"#])
        == "env DENO_SERVE_ADDRESS=tcp:127.0.0.1:$PORT deno task dev")
    let served =
      #"{ /* own */ "tasks": {"start": {"command": "deno serve --port 80 -R app.ts"}}, }"#
    #expect(try start("served", ["deno.jsonc": served]) == "deno serve \(flags) -R app.ts")

    #expect(
      try start("flat", ["flat.csproj": ""]) == "dotnet run --urls http://127.0.0.1:$PORT")
    let web = #"<Project Sdk="Microsoft.NET.Sdk.Web">"#
    #expect(
      try start(
        "deep", ["deep.sln": "", "A.Lib/A.Lib.csproj": "<Project>", "My Web/My Web.csproj": web])
        == "dotnet run --project \"My Web/My Web.csproj\" --urls http://127.0.0.1:$PORT")
    #expect(try start("page", ["index.html": "", "tool/tool.csproj": web]) == nil)
  }

  @Test func aFoundFrameworkSaysWhatItNeedsUntilItsSettingsHoldIt() throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appending(path: "c f \(UUID().uuidString.prefix(8))")
    defer { try? files.removeItem(at: root) }
    let write = { (text: String, path: String) in
      let place = root.appending(path: path)
      try files.createDirectory(
        at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
      try Data(text.utf8).write(to: place)
    }
    try write("export default {}", "front/next.config.ts")
    let front = Site(name: "front", folder: root.appending(path: "front"))
    #expect(front.framework?.name == "Next.js")
    #expect(front.framework?.values == ["NEXT_TELEMETRY_DISABLED": "1"])
    #expect(front.advice?.contains("allowedDevOrigins: [\"front.local\"]") == true)
    try write("export default { allowedDevOrigins: [] }", "front/next.config.ts")
    #expect(front.advice == nil)

    try write("", "office/manage.py")
    try write("ALLOWED_HOSTS = []", "office/config/settings.py")
    let office = Site(name: "office", folder: root.appending(path: "office"))
    #expect(office.framework?.start == "python3 manage.py runserver 127.0.0.1:$PORT")
    #expect(office.advice?.contains("ALLOWED_HOSTS") == true)
    try write(SiteSource.djangoBehindTheWebServer, "office/config/settings.py")
    #expect(office.advice == nil)

    try write("", "plain/go.mod")
    let plain = Site(name: "plain", folder: root.appending(path: "plain"))
    #expect(plain.framework?.start == "go run ." && plain.advice == nil)

    try write("{:phoenix, \"~> 1.7\"}", "older/mix.exs")
    try write("http: [ip: {127, 0, 0, 1}, port: 4000],", "older/config/dev.exs")
    let older = Site(name: "older", folder: root.appending(path: "older"))
    #expect(older.advice?.contains("config/dev.exs") == true)
    try write("http: [ip: {127, 0, 0, 1}],", "older/config/dev.exs")
    #expect(older.advice == nil)
    #expect(Site.frameworks["rails"]?.values == ["RAILS_DEVELOPMENT_HOSTS": ".local"])
    #expect(SiteTemplate.next.values == ["NEXT_TELEMETRY_DISABLED": "1"])
    #expect(SiteTemplate.vite.values == ["__VITE_ADDITIONAL_SERVER_ALLOWED_HOSTS": ".local"])
    #expect(SiteTemplate.aspnet.start == "dotnet run --urls http://127.0.0.1:$PORT")
    #expect(SiteSource.versions(of: .vite, in: Data()) == [] && SiteTemplate.vite.kinds.count == 8)
    #expect(
      SiteTemplate.allCases.allSatisfy {
        ($0.start == nil) == ($0.webRoot != nil || $0 == .wordpress || $0 == .html)
      })
    #expect(SiteTemplate.html.needs.isEmpty && !SiteTemplate.html.isPHP)
    #expect(SiteTemplate.allCases.filter(\.isPHP) == [.laravel, .symfony, .wordpress, .php])
    #expect(
      SiteTemplate.allCases.map(\.word) == [
        "laravel", "symfony", "wordpress", "php", "static", "next", "vite", "django", "phoenix",
        "aspnet", "deno", "go", "rust", "laravel-go", "laravel-rust",
      ])
    try SiteSource.create(.html, in: root.appending(path: "leaflet"), launchers: root)
    let leaflet = Site(name: "leaflet", folder: root.appending(path: "leaflet"))
    #expect(leaflet.mark == SiteTemplate.html.mark && leaflet.framework == nil)
    #expect(
      try String(contentsOf: leaflet.folder.appending(path: "index.html"), encoding: .utf8)
        .contains("<title>leaflet</title>"))
  }
}
