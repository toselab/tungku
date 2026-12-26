import Foundation

public struct Framework: Sendable {
  public let name: String
  public var start: String?
  public var values: [String: String] = [:]
  public var advice: String?
  public var settings: [String] = []
  public var settled = ""
  public var more: [SiteCommand] = []
}

extension Site {
  // note: what a framework that was found in a folder is called, how its own server is
  // started, the values it needs to answer at a name that ends in .local, and what the person
  // has to add in the project's own files, which the app does not change. Rails takes one
  // level of names below .local, so a branch site of it needs its own name in that value;
  // the value of Node.js is read by Vite, which refuses other names without it. Phoenix
  // reads PORT in its config/runtime.exs since 1.8.
  public static var frameworks: [String: Framework] {
    [
      "statamic": Framework(name: "Statamic"), "laravel": Framework(name: "Laravel"),
      "wordpress": Framework(name: "WordPress"), "drupal": Framework(name: "Drupal"),
      "craftcms": Framework(name: "Craft CMS"), "symfony": Framework(name: "Symfony"),
      "codeigniter": Framework(name: "CodeIgniter"), "cakephp": Framework(name: "CakePHP"),
      "joomla": Framework(name: "Joomla"),
      "rails": Framework(
        name: "Rails", start: "bin/rails server -b 127.0.0.1 -p $PORT",
        values: ["RAILS_DEVELOPMENT_HOSTS": ".local"]),
      "django": Framework(
        name: "Django", start: "python3 manage.py runserver 127.0.0.1:$PORT",
        advice: localized(
          """
          Django answers only the names in ALLOWED_HOSTS. In its settings.py, set \
          ALLOWED_HOSTS = [".local", "localhost", "127.0.0.1"] and \
          SECURE_PROXY_SSL_HEADER = ("HTTP_X_FORWARDED_PROTO", "https").
          """),
        settings: ["settings.py"], settled: "SECURE_PROXY_SSL_HEADER"),
      "nextdotjs": Framework(
        name: "Next.js", start: "npm run dev -- --hostname 127.0.0.1 --port $PORT",
        values: ["NEXT_TELEMETRY_DISABLED": "1"],
        advice: localized(
          """
          Next.js sends its development files only to addresses it knows. In its \
          next.config file, add allowedDevOrigins: ["{address}"].
          """),
        settings: ["next.config.ts", "next.config.mjs", "next.config.js"],
        settled: "allowedDevOrigins"),
      "vite": Framework(
        name: "Vite", start: "npm run dev -- --host 127.0.0.1 --port $PORT",
        values: ["__VITE_ADDITIONAL_SERVER_ALLOWED_HOSTS": ".local"]),
      "phoenix": Framework(
        name: "Phoenix", start: "mix phx.server",
        advice: localized(
          """
          Phoenix before 1.8 keeps its port in config/dev.exs, so this site does not answer. \
          There, in place of the number after port:, write \
          String.to_integer(System.get_env("PORT") || "4000").
          """)),
      "dotnet": Framework(name: ".NET", start: "dotnet run --urls http://127.0.0.1:$PORT"),
      "deno": Framework(
        name: "Deno", start: "deno serve --watch -R --host 127.0.0.1 --port $PORT main.ts"),
      "laravelgo": Framework(name: "Laravel Go", start: laravelServer, more: laravelMore),
      "laravelrust": Framework(name: "Laravel Rust", start: laravelServer, more: laravelMore),
      "rust": Framework(name: "Rust", start: "cargo run"),
      "go": Framework(name: "Go", start: "go run ."),
      "python": Framework(name: "Python"), "ruby": Framework(name: "Ruby"),
      "elixir": Framework(name: "Elixir", start: "mix run --no-halt"),
      "node": Framework(
        name: "Node.js", start: "npm run dev -- --port $PORT",
        values: ["__VITE_ADDITIONAL_SERVER_ALLOWED_HOSTS": ".local"]),
    ]
  }

  // note: Laravel Go and Laravel Rust start three programs. The pages are built into
  // public/build and built again at a change, in place of Vite's own server: its scripts come
  // from http://localhost, which Safari refuses on a page served over HTTPS (measured
  // 2026-12-20), and which no other device reaches.
  static let laravelServer = "env SERVER_PORT=$PORT npm run dev:server"
  static let laravelMore = [
    SiteCommand(name: "Queue", command: "npm run dev:queue", runs: true),
    SiteCommand(name: "Assets", command: "npm run build -- --watch", runs: true),
  ]

  public var framework: Framework? {
    let mark = mark
    var found = Self.frameworks[mark]
    if mark == "deno", let start = denoStart { found?.start = start }
    if let project = mark == "dotnet" ? dotNetProject : nil, project != "." {
      found?.start = "dotnet run --project \"\(project)\" --urls http://127.0.0.1:$PORT"
    }
    return found
  }

  private func text(of file: String) -> String? {
    try? String(contentsOf: folder.appending(path: file), encoding: .utf8)
  }

  // note: a task of deno.json that opens its server in its own code takes the address from
  // DENO_SERVE_ADDRESS (tried with Deno 2.9.10); `deno serve` may listen only at the address
  // its own flags name, so there the task's command is written with ours.
  private var denoStart: String? {
    let settings = (text(of: "deno.json") ?? text(of: "deno.jsonc")).flatMap {
      try? JSONSerialization.jsonObject(with: Data($0.utf8), options: .json5Allowed)
        as? [String: Any]
    }
    let tasks = settings?["tasks"] as? [String: Any] ?? [:]
    let command = { (name: String) in
      tasks[name] as? String ?? (tasks[name] as? [String: Any])?["command"] as? String
    }
    guard let name = ["dev", "start", "serve"].first(where: { command($0) != nil }),
      let task = command(name)
    else {
      return ["main.ts", "server.ts", "main.js", "server.js", "mod.ts"].first {
        text(of: $0) != nil
      }.map { "deno serve --watch -R --host 127.0.0.1 --port $PORT \($0)" }
    }
    if task.hasPrefix("deno serve "), SiteCommand(name: "Server", command: task).problem == nil {
      return "deno serve --host 127.0.0.1 --port $PORT"
        + task.dropFirst(10).replacing(/\ --(host|port)[= ]\S+/, with: "")
    }
    return task.contains("vite")
      ? "deno task \(name) --host 127.0.0.1 --port $PORT"
      : "env DENO_SERVE_ADDRESS=tcp:127.0.0.1:$PORT deno task \(name)"
  }

  // note: the project file of the folder, or of a folder one level below it, where a web
  // project comes first; one that lies deeper is not found.
  private var dotNetProject: String? {
    let names = { (place: URL) in
      ((try? FileManager.default.contentsOfDirectory(atPath: place.path)) ?? []).sorted()
    }
    let projects = { (names: [String]) in
      names.filter { $0.hasSuffix(".csproj") || $0.hasSuffix(".fsproj") }
    }
    let here = names(folder)
    if !projects(here).isEmpty { return "." }
    guard !here.contains("index.html") else { return nil }
    let below = here.filter { !$0.hasPrefix(".") && $0 != "node_modules" }.prefix(50)
      .flatMap { place in projects(names(folder.appending(path: place))).map { "\(place)/\($0)" } }
      .filter { $0.wholeMatch(of: /[^"$`\\;&|<>]+/) != nil }
    return below.first { text(of: $0)?.contains("Microsoft.NET.Sdk.Web") == true } ?? below.first
  }

  // note: the advice of the site's framework, left out once a settings file in the folder,
  // or in a folder one level below it, names what the advice asks for.
  public var advice: String? {
    guard let framework, let advice = framework.advice else { return nil }
    if mark == "phoenix" {
      let fixed = text(of: "config/dev.exs")?.contains(/http:\s*\[[^\]]*\bport:\s*\d/)
      return fixed == true ? advice : nil
    }
    let below =
      (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil))
      ?? []
    let isSettled = framework.settings.contains { name in
      ([folder] + below).contains {
        (try? String(contentsOf: $0.appending(path: name), encoding: .utf8))?
          .contains(framework.settled) == true
      }
    }
    return isSettled ? nil : advice.replacing("{address}", with: "\(name).local")
  }

  private static let marks: [(name: String, files: [String])] = [
    ("statamic", ["please"]), ("laravel", ["artisan"]), ("wordpress", ["wp-load.php"]),
    ("drupal", ["core/lib/Drupal.php"]), ("craftcms", ["craft"]),
    ("symfony", ["symfony.lock", "bin/console"]), ("codeigniter", ["spark"]),
    ("cakephp", ["bin/cake"]), ("joomla", ["administrator/manifests/files/joomla.xml"]),
    ("rails", ["bin/rails"]), ("django", ["manage.py"]),
    ("nextdotjs", ["next.config.js", "next.config.mjs", "next.config.ts"]),
    ("rust", ["Cargo.toml"]), ("go", ["go.mod"]),
    ("python", ["pyproject.toml", "requirements.txt"]), ("ruby", ["Gemfile"]),
    ("elixir", ["mix.exs"]), ("deno", ["deno.json", "deno.jsonc"]),
  ]

  public var mark: String {
    let files = FileManager.default
    let has = { (file: String) in
      [folder, documentRoot].contains { files.fileExists(atPath: $0.appending(path: file).path) }
    }
    let found = Self.marks.first { $0.files.contains(where: has) }?.name
    let holds = { (file: String, words: String) in text(of: file)?.contains(words) == true }
    if found == "elixir", holds("mix.exs", "{:phoenix,") { return "phoenix" }
    if found == "go", holds("go.mod", "go.laravel.com") { return "laravelgo" }
    if found == "rust", holds("Cargo.toml", "laravel-rust") { return "laravelrust" }
    if let found { return found }
    if php != nil { return "php" }
    if ["ts", "js", "mjs"].contains(where: { has("vite.config.\($0)") }) { return "vite" }
    if has("package.json") { return "node" }
    return dotNetProject == nil ? "html5" : "dotnet"
  }
}
