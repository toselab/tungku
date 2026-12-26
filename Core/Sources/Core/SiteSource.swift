import CryptoKit
import Foundation

public enum SiteTemplate: String, CaseIterable, Identifiable, Sendable {
  case laravel = "Laravel"
  case symfony = "Symfony"
  case wordpress = "WordPress"
  case php = "Empty PHP"
  case html = "Static HTML"
  case next = "Next.js"
  case vite = "Vite"
  case django = "Django"
  case phoenix = "Phoenix"
  case aspnet = "ASP.NET Core"
  case deno = "Deno"
  case go = "Go"
  case rust = "Rust"
  case laravelGo = "Laravel Go"
  case laravelRust = "Laravel Rust"

  public var id: String { rawValue }

  public var title: String {
    switch self {
    case .php: localized("Empty PHP")
    case .html: localized("Static HTML")
    default: rawValue
    }
  }

  public var isPHP: Bool { needs.contains("php") }

  public var word: String {
    switch self {
    case .html: "static"
    case .laravelGo: "laravel-go"
    case .laravelRust: "laravel-rust"
    default: "\(self)"
    }
  }

  // note: Laravel's own frameworks in Go and in Rust are languages of the Laravel tile, not
  // tiles of their own.
  public var family: SiteTemplate { self == .laravelGo || self == .laravelRust ? .laravel : self }

  // note: a new project of these can keep its data in a PostgreSQL server of the app; Phoenix
  // and Django keep it in SQLite in the folder when none is chosen. Rust is linked by cc.
  public var takesPostgreSQL: Bool { family != self || self == .phoenix || self == .django }

  public var compiles: Bool { self == .rust || self == .laravelRust }

  public var package: String? {
    switch self {
    case .laravel: "laravel/laravel"
    case .symfony: "symfony/skeleton"
    default: nil
    }
  }

  public var webRoot: String? { isPHP && self != .wordpress ? "public" : nil }

  var versionParts: Int { self == .laravel ? 1 : 2 }

  public var mark: String {
    switch self {
    case .next: "nextdotjs"
    case .php: "php"
    case .html: "html5"
    case .aspnet: "dotnet"
    case .laravelGo: "laravelgo"
    case .laravelRust: "laravelrust"
    default: rawValue.lowercased()
    }
  }

  public var needs: [String] {
    switch self {
    case .laravel, .symfony: ["php", "composer"]
    case .wordpress, .php: ["php"]
    case .html: []
    case .next, .vite: ["node"]
    case .django: ["python"]
    case .phoenix: ["erlang", "elixir"]
    case .aspnet: ["dotnet"]
    case .deno: ["deno"]
    case .go: ["go"]
    case .rust: ["rust"]
    case .laravelGo: ["go", "node", "laravel"]
    case .laravelRust: ["rust", "node", "laravel"]
    }
  }

  // note: the command of each that makes the project; the three without one are written or
  // fetched by the app itself: two need PHP only to be served, and Static HTML needs no
  // language. Rails is not among them: its
  // generator and its install tasks run Ruby by a path they do not quote, and the app's Ruby
  // lives in a folder whose path has a space (measured 2026-12-20); a Rails project that
  // exists is served.
  var tool: String? {
    switch self {
    case .laravel, .symfony: "composer"
    case .wordpress, .php, .html: nil
    case .next, .vite: "npx"
    case .django: "python3"
    case .phoenix: "mix"
    case .aspnet: "dotnet"
    case .deno: "deno"
    case .go: "go"
    case .rust: "cargo"
    case .laravelGo, .laravelRust: "laravel"
    }
  }

  public var language: String {
    switch self {
    case .laravel, .symfony: localized("PHP and Composer")
    case .wordpress, .php: "PHP"
    case .html: "HTML"
    case .next, .vite: "Node.js"
    case .django: "Python"
    case .phoenix: localized("Erlang and Elixir")
    case .aspnet: ".NET"
    case .deno: "Deno"
    case .go: "Go"
    case .rust: "Rust"
    case .laravelGo: localized("Go, Node.js and the Laravel CLI")
    case .laravelRust: localized("Rust, Node.js and the Laravel CLI")
    }
  }

  public var start: String? {
    switch self {
    case .laravel, .symfony, .wordpress, .php, .html: nil
    case .next: "npm run dev -- --hostname 127.0.0.1 --port $PORT"
    case .django: ".venv/bin/python manage.py runserver 127.0.0.1:$PORT"
    case .go: "go run ."
    case .rust: "cargo run"
    case .vite, .phoenix, .aspnet, .deno, .laravelGo, .laravelRust:
      Site.frameworks[mark]?.start
    }
  }

  public var more: [SiteCommand] { Site.frameworks[mark]?.more ?? [] }

  // note: Vite's own templates, each in TypeScript; the chosen one travels where the version
  // of a PHP framework does.
  public var kinds: [String] {
    self == .vite
      ? ["React", "Vue", "Svelte", "Solid", "Preact", "Lit", "Qwik", "Vanilla"] : []
  }

  public var values: [String: String] { Site.frameworks[mark]?.values ?? [:] }

  public var summary: String {
    switch self {
    case .laravel: localized("PHP. Composer makes it from Laravel's own starter project.")
    case .symfony: localized("PHP. Composer makes it from Symfony's skeleton.")
    case .wordpress: localized("PHP. Downloaded from wordpress.org and checked.")
    case .php: localized("PHP. One page, public/index.php, that says it works.")
    case .html:
      localized(
        "HTML. One page, index.html, that the web server sends as it is. No language is needed.")
    case .next:
      localized(
        """
        Node.js. Made by create-next-app with its own choices: TypeScript, Tailwind CSS \
        and the App Router.
        """)
    case .vite:
      localized("Node.js. Made by create-vite from the template you choose, in TypeScript.")
    case .django:
      localized(
        """
        Python. Django in the folder's own .venv, with a project named config. Its data is \
        in PostgreSQL, or in SQLite in the folder.
        """)
    case .phoenix:
      localized(
        """
        Elixir. Made by mix phx.new with its own choices. Its data is in PostgreSQL, or in \
        SQLite in the folder.
        """)
    case .aspnet:
      localized(".NET. Made by dotnet new web: one Program.cs that answers \"Hello World!\".")
    case .deno:
      localized("Deno. Made by deno init --serve: one main.ts that deno serve answers with.")
    case .go:
      localized("Go. One file, main.go, that answers with Go's own net/http and no packages.")
    case .rust:
      localized("Rust. A Cargo project that answers through Axum; its first start compiles it.")
    case .laravelGo:
      localized(
        """
        Go. The Laravel CLI makes it, with React pages that Vite builds. \
        Laravel Go is in beta.
        """)
    case .laravelRust:
      localized(
        """
        Rust. The Laravel CLI makes it, with React pages that Vite builds. \
        It compiles for a minute or two and takes 1.7 GB. Laravel Rust is in beta.
        """)
    }
  }
}

public enum SiteSource {
  static let path = "/usr/bin:/bin:/usr/sbin:/sbin"

  private static func environment(launchers: URL? = nil) -> [String: String] {
    var environment = ProcessInfo.processInfo.environment.filter {
      ["HOME", "USER", "LOGNAME", "TMPDIR", "LANG"].contains($0.key)
    }
    environment["PATH"] = (launchers.map { "\($0.path):" } ?? "") + path
    environment["GIT_TERMINAL_PROMPT"] = "0"
    environment["COMPOSER_NO_INTERACTION"] = "1"
    environment["NEXT_TELEMETRY_DISABLED"] = "1"
    environment["PIP_DISABLE_PIP_VERSION_CHECK"] = "1"
    return environment
  }

  private static func checkIsNew(_ folder: URL) throws {
    if FileManager.default.fileExists(atPath: folder.path) {
      throw SiteProblem(
        message: localized("\(folder.lastPathComponent) already exists in that folder."))
    }
    try FileManager.default.createDirectory(
      at: folder.deletingLastPathComponent(), withIntermediateDirectories: true)
  }

  public static func clone(_ address: String, into folder: URL) throws {
    let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !address.isEmpty, !address.hasPrefix("-"), !address.contains(where: \.isNewline) else {
      throw SiteProblem(message: localized("That is not a Git address."))
    }
    try checkIsNew(folder)
    try removingOnFailure(folder) {
      try Tool.run(
        "/usr/bin/git", ["clone", "--quiet", "--", address, folder.path],
        environment: environment())
    }
  }

  private static func removingOnFailure(_ folder: URL, _ work: () throws -> Void) throws {
    do {
      try work()
    } catch {
      try? FileManager.default.removeItem(at: folder)
      throw error
    }
  }

  public static func versions(of template: SiteTemplate, in list: Data) -> [String] {
    struct Listing: Decodable {
      struct Release: Decodable { let version: String }
      let packages: [String: [Release]]
    }
    guard let package = template.package,
      let releases = (try? JSONDecoder().decode(Listing.self, from: list))?.packages[package]
    else { return [] }
    var lines: [String] = []
    for release in releases {
      let version =
        release.version.hasPrefix("v") ? String(release.version.dropFirst()) : release.version
      guard version.wholeMatch(of: /[0-9]+(\.[0-9]+)*/) != nil else { continue }
      let line = version.split(separator: ".").prefix(template.versionParts).joined(separator: ".")
      if !lines.contains(line) { lines.append(line) }
    }
    return Array(
      lines.sorted { $0.compare($1, options: .numeric) == .orderedDescending }.prefix(4))
  }

  public static func versions(of template: SiteTemplate) async -> [String] {
    guard template.kinds.isEmpty else { return template.kinds }
    guard let package = template.package,
      let list = URL(string: "https://repo.packagist.org/p2/\(package).json"),
      let (data, _) = try? await URLSession.shared.data(from: list)
    else { return [] }
    return versions(of: template, in: data)
  }

  public typealias NewDatabase = (name: String, user: String, port: Int)

  public static func create(
    _ template: SiteTemplate, version: String? = nil, php: String? = nil, in folder: URL,
    launchers: URL, postgreSQL: NewDatabase? = nil
  ) throws {
    try checkIsNew(folder)
    try removingOnFailure(folder) {
      try make(
        template, version: version, php: php, in: folder, launchers: launchers,
        postgreSQL: postgreSQL)
    }
  }

  private static func make(
    _ template: SiteTemplate, version: String?, php: String?, in folder: URL, launchers: URL,
    postgreSQL: NewDatabase?
  ) throws {
    let files = FileManager.default
    let name = folder.lastPathComponent
    let parent = folder.deletingLastPathComponent()
    if let tool = template.tool,
      !files.isExecutableFile(atPath: launchers.appending(path: tool).path)
    {
      throw SiteProblem(
        message: template.needs.count > 1
          ? localized("\(template.title) needs \(template.language): add them first.")
          : localized("\(template.title) needs \(template.language): add it first."))
    }
    let shell = { (script: String, words: [String]) in
      _ = try Tool.run(
        "/bin/sh", ["-c", script, "sh"] + words, in: parent,
        environment: environment(launchers: launchers))
    }
    let write = { (text: String, path: String) in
      try text.write(to: folder.appending(path: path), atomically: true, encoding: .utf8)
    }
    switch template {
    case .laravel, .symfony:
      guard let package = template.package else { return }
      let ofLine = launchers.appending(path: "composer\(php ?? "")").path
      try Tool.run(
        files.isExecutableFile(atPath: ofLine)
          ? ofLine : launchers.appending(path: "composer").path,
        [
          "create-project", "--no-interaction", "--no-progress", "--prefer-dist", package,
          folder.path,
        ]
          + (version.map { ["\($0).*"] } ?? []),
        in: parent, environment: environment(launchers: launchers))
    case .next:
      try shell(
        "npx --yes create-next-app@latest \"$1\" --yes --use-npm --no-agent-feedback", [name])
      let settings = folder.appending(path: "next.config.ts")
      if let text = try? String(contentsOf: settings, encoding: .utf8) {
        let opening = "const nextConfig: NextConfig = {"
        try text.replacing(
          opening,
          with: "\(opening)\n  allowedDevOrigins: [\"\(name).local\", \"*.\(name).local\"],",
          maxReplacements: 1
        ).write(to: settings, atomically: true, encoding: .utf8)
      }
    case .vite:
      try shell(
        "npx --yes create-vite@latest \"$1\" --template \"$2\" --no-interactive && "
          + "cd \"$1\" && npm install --no-fund --no-audit",
        [name, "\((version ?? template.kinds[0]).lowercased())-ts"])
    case .phoenix:
      let app = name.replacing("-", with: "_")
      try shell(
        "mix local.hex --force && mix local.rebar --force && "
          + "mix archive.install hex phx_new --force && "
          + "mix phx.new \"$1\" --app \"$2\" --database \"$3\" --install"
          + (postgreSQL == nil ? " && cd \"$1\" && mix ecto.create" : ""),
        [
          name, name.first?.isNumber == true ? "site_\(app)" : app,
          postgreSQL == nil ? "sqlite3" : "postgres",
        ])
      if let postgreSQL {
        let settings = folder.appending(path: "config/dev.exs")
        let text = try String(contentsOf: settings, encoding: .utf8)
        guard let repo = text.firstMatch(of: /config :(\w+), ([\w.]+\.Repo),/) else {
          throw SiteProblem(
            message: localized(
              "config/dev.exs does not name the database the way Phoenix writes it."))
        }
        try (text + phoenix(repo.1, repo.2, in: postgreSQL))
          .write(to: settings, atomically: true, encoding: .utf8)
      }
    case .laravelGo, .laravelRust:
      try shell("laravel new \"$1\" \"$2\"", [name, template == .laravelGo ? "--go" : "--rust"])
    case .aspnet: try shell("dotnet new web -o \"$1\" --no-update-check", [name])
    case .deno: try shell("deno init --serve \"$1\"", [name])
    case .django:
      try shell(
        "mkdir \"$1\" && cd \"$1\" && python3 -m venv .venv && "
          + ".venv/bin/pip install --quiet django ${2:+\"$2\"} && "
          + ".venv/bin/django-admin startproject config .",
        [name, postgreSQL == nil ? "" : "psycopg[binary]"])
      let settings = folder.appending(path: "config/settings.py")
      try
        (String(contentsOf: settings, encoding: .utf8) + djangoBehindTheWebServer
        + (postgreSQL.map(django) ?? ""))
        .write(to: settings, atomically: true, encoding: .utf8)
    case .go:
      try shell("mkdir \"$1\" && cd \"$1\" && go mod init \"$1\"", [name])
      try write(goStarter, "main.go")
    case .rust:
      try shell(
        "cargo new --name \"$2\" \"$1\" && cd \"$1\" && cargo add axum@0.8 && "
          + "cargo add tokio@1 --features macros,rt-multi-thread,net",
        [name, name.first?.isNumber == true ? "site-\(name)" : name])
      try write(rustStarter, "src/main.rs")
    case .wordpress:
      let work = files.temporaryDirectory.appending(path: "wordpress-\(UUID().uuidString)")
      try files.createDirectory(at: work, withIntermediateDirectories: true)
      defer { try? files.removeItem(at: work) }
      let archive = work.appending(path: "latest.tar.gz")
      let fetch = { (address: String, file: URL) in
        try Tool.run(
          "/usr/bin/curl", ["-fsSL", "--proto", "=https", "-m", "300", "-o", file.path, address])
      }
      try fetch("https://wordpress.org/latest.tar.gz", archive)
      try fetch("https://wordpress.org/latest.tar.gz.sha1", work.appending(path: "sha1"))
      let wanted = try String(contentsOf: work.appending(path: "sha1"), encoding: .utf8)
        .trimmingCharacters(in: .whitespacesAndNewlines)
      let found = Insecure.SHA1.hash(data: try Data(contentsOf: archive))
        .map { String(format: "%02x", $0) }.joined()
      guard found == wanted else {
        throw SiteProblem(
          message: localized("The WordPress download does not match its checksum."))
      }
      try files.createDirectory(at: folder, withIntermediateDirectories: true)
      try Tool.run(
        "/usr/bin/tar", ["-xzf", archive.path, "-C", folder.path, "--strip-components", "1"])
    case .php:
      let webRoot = folder.appending(path: "public")
      try files.createDirectory(at: webRoot, withIntermediateDirectories: true)
      try "<?php\n\necho 'It works. PHP ', PHP_VERSION;\n".write(
        to: webRoot.appending(path: "index.php"), atomically: true, encoding: .utf8)
    case .html:
      try files.createDirectory(at: folder, withIntermediateDirectories: true)
      try write(htmlStarter.replacing("{name}", with: name), "index.html")
    }
  }

  // note: Laravel Go and Laravel Rust keep sessions, cache and queue in PostgreSQL. With a
  // database its address is written; without one, the three are kept where none is needed,
  // so the site opens. Other lines of .env stay as Laravel wrote them.
  public static func configureLaravel(_ folder: URL, address: String, database: String?) throws {
    let env = folder.appending(path: ".env")
    let withoutDatabase = [
      "DATABASE_URL=", "SESSION_DRIVER=cookie", "CACHE_STORE=memory", "QUEUE_CONNECTION=sync",
    ]
    let lines =
      ["APP_URL=\(address)"] + (database.map { ["DATABASE_URL=\($0)"] } ?? withoutDatabase)
    try Connections.merge(lines, into: String(contentsOf: env, encoding: .utf8), adding: false)
      .text.write(to: env, atomically: true, encoding: .utf8)
  }

  // note: run once the database exists. Phoenix has no tables of its own yet: its run makes
  // the one that records migrations, which shows that the project reaches the database.
  public static func migrate(_ template: SiteTemplate, _ folder: URL, launchers: URL) throws {
    let (tool, arguments) =
      switch template {
      case .django: (folder.appending(path: ".venv/bin/python"), ["manage.py", "migrate"])
      case .phoenix: (launchers.appending(path: "mix"), ["ecto.migrate"])
      default: (launchers.appending(path: "laravel"), ["migrate"])
      }
    _ = try Tool.run(
      tool.path, arguments, in: folder, environment: environment(launchers: launchers))
  }

  // note: both are added at the end of the file the framework wrote, where the later value
  // wins, so no line of the framework's own is changed. Ecto takes the user, the address and
  // the name from `url`; the app's PostgreSQL asks this Mac for no password.
  static func phoenix(_ app: Substring, _ repo: Substring, in database: NewDatabase) -> String {
    """

    # Added when the site was made: its data is in PostgreSQL on this Mac.
    config :\(app), \(repo),
      url: "ecto://\(database.user)@127.0.0.1:\(database.port)/\(database.name)"

    """
  }

  static func django(_ database: NewDatabase) -> String {
    """

    # Added when the site was made: its data is in PostgreSQL on this Mac.
    DATABASES = {
        "default": {
            "ENGINE": "django.db.backends.postgresql",
            "NAME": "\(database.name)",
            "USER": "\(database.user)",
            "HOST": "127.0.0.1",
            "PORT": "\(database.port)",
        }
    }

    """
  }

  static let djangoBehindTheWebServer = """

    # Added when the site was made: it answers at a name that ends in .local, behind HTTPS.
    ALLOWED_HOSTS = [".local", "localhost", "127.0.0.1"]
    SECURE_PROXY_SSL_HEADER = ("HTTP_X_FORWARDED_PROTO", "https")

    """

  static let htmlStarter = """
    <!doctype html>
    <html lang="en">
      <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>{name}</title>
      </head>
      <body>
        <p>It works. The web server is sending this page as it is.</p>
      </body>
    </html>

    """

  static let goStarter = """
    package main

    import (
    \t"fmt"
    \t"log"
    \t"net/http"
    \t"os"
    )

    func main() {
    \tport := os.Getenv("PORT")
    \tif port == "" {
    \t\tport = "8080"
    \t}
    \thttp.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) {
    \t\tfmt.Fprintln(w, "It works. Go is serving this page.")
    \t})
    \tlog.Fatal(http.ListenAndServe("127.0.0.1:"+port, nil))
    }

    """

  static let rustStarter = """
    use axum::{Router, routing::get};

    #[tokio::main]
    async fn main() {
        let port = std::env::var("PORT").unwrap_or_else(|_| "8080".into());
        let page = get(|| async { "It works. Rust and Axum are serving this page." });
        let app = Router::new().route("/", page);
        let address = format!("127.0.0.1:{port}");
        let listener = tokio::net::TcpListener::bind(address).await.unwrap();
        axum::serve(listener, app).await.unwrap();
    }

    """

  // note: the four lines of the database in a WordPress site's wp-config.php are replaced; a
  // line that is missing is not added, and the file as it was is kept under another name.
  public static func setDatabase(
    _ database: (name: String, user: String, port: Int), inWordPressAt folder: URL,
    copyNamed copy: String
  ) throws {
    let config = folder.appending(path: "wp-config.php")
    var text = try String(contentsOf: config, encoding: .utf8)
    let values = [
      ("DB_NAME", database.name), ("DB_USER", database.user), ("DB_PASSWORD", ""),
      ("DB_HOST", "127.0.0.1:\(database.port)"),
    ]
    for (key, value) in values {
      let line = try Regex("define\\(\\s*['\"]\(key)['\"]\\s*,[^\\n]*\\)\\s*;")
      let quoted = value.replacing("\\", with: "\\\\").replacing("'", with: "\\'")
      text.replace(line, with: "define( '\(key)', '\(quoted)' );", maxReplacements: 1)
    }
    _ = try Connections.keep(config, named: copy)
    try text.write(to: config, atomically: true, encoding: .utf8)
  }

  // note: only files of a site made a moment ago are written: values that the new .env already
  // names (also as a comment) are set, others are left out; WordPress gets its wp-config.php.
  public static func configure(
    _ folder: URL, address: String, lines: [String],
    database: (name: String, user: String, port: Int)?
  ) throws {
    let env = folder.appending(path: ".env")
    if let text = try? String(contentsOf: env, encoding: .utf8) {
      try Connections.merge(["APP_URL=\(address)"] + lines, into: text, adding: false).text
        .write(to: env, atomically: true, encoding: .utf8)
    }
    let sample = folder.appending(path: "wp-config-sample.php")
    let config = folder.appending(path: "wp-config.php")
    if let database, !FileManager.default.fileExists(atPath: config.path),
      var text = try? String(contentsOf: sample, encoding: .utf8)
    {
      text = text.replacing("database_name_here", with: database.name)
        .replacing("username_here", with: database.user).replacing("password_here", with: "")
        .replacing("'localhost'", with: "'127.0.0.1:\(database.port)'")
      let letters = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
      while let phrase = text.range(of: "put your unique phrase here") {
        text.replaceSubrange(
          phrase, with: String((0..<64).compactMap { _ in letters.randomElement() }))
      }
      try text.write(to: config, atomically: true, encoding: .utf8)
    }
  }
}
