import Foundation
import Testing

@testable import Core

@Suite struct SiteSourceTests {
  let root = FileManager.default.temporaryDirectory
    .appending(path: "c o \(UUID().uuidString.prefix(8))")

  @Test func readsTheNewestLinesFromAPackageList() {
    let list = Data(
      """
      {"packages":{"laravel/laravel":[{"version":"v13.2.0"},{"version":"v13.1.9"},
      {"version":"v12.9.1"},{"version":"13.x-dev"},{"version":"v11.0.0-beta"},{"version":"v11.6.1"},
      {"version":"v10.3.3"},{"version":"v9.5.2"}]}}
      """.utf8)
    #expect(SiteSource.versions(of: .laravel, in: list) == ["13", "12", "11", "10"])
    #expect(SiteSource.versions(of: .symfony, in: list).isEmpty)
    #expect(SiteSource.versions(of: .wordpress, in: list).isEmpty)
  }

  @Test func makesAnEmptyPHPSiteAndRefusesAFolderThatExists() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let folder = root.appending(path: "new site")
    try SiteSource.create(.php, in: folder, launchers: root)
    #expect(
      try String(contentsOf: folder.appending(path: "public/index.php"), encoding: .utf8)
        .hasPrefix("<?php"))
    #expect(throws: SiteProblem.self) {
      try SiteSource.create(.php, in: folder, launchers: root)
    }
    #expect(throws: SiteProblem.self) {
      try SiteSource.create(.laravel, in: root.appending(path: "other"), launchers: root)
    }
  }

  @Test func composerRunsOnTheLineThatIsAskedFor() throws {
    let files = FileManager.default
    defer { try? files.removeItem(at: root) }
    try files.createDirectory(at: root, withIntermediateDirectories: true)
    for name in ["composer", "composer8.4"] {
      let program = root.appending(path: name)
      try "#!/bin/sh\necho \(name) \"$@\" >> '\(root.path)/said'\n"
        .write(to: program, atomically: true, encoding: .utf8)
      try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
    }
    for (name, version, php) in [("a", "12", "8.4"), ("b", nil, "8.5"), ("c", nil, nil)] {
      try? SiteSource.create(
        .laravel, version: version, php: php, in: root.appending(path: name), launchers: root)
    }
    let said = try String(contentsOf: root.appending(path: "said"), encoding: .utf8)
      .split(separator: "\n")
    #expect(said.map { $0.prefix { $0 != " " } } == ["composer8.4", "composer", "composer"])
    #expect(said.first?.hasSuffix(" 12.*") == true)
  }

  @Test func clonesAGitAddressAndRefusesAnOption() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let origin = root.appending(path: "origin repo")
    try FileManager.default.createDirectory(at: origin, withIntermediateDirectories: true)
    try "hello".write(to: origin.appending(path: "index.html"), atomically: true, encoding: .utf8)
    let git = { (arguments: [String]) in
      _ = try Tool.run(
        "/usr/bin/git",
        ["-c", "user.name=Test", "-c", "user.email=test@example.invalid"] + arguments, in: origin)
    }
    try git(["init", "--quiet"])
    try git(["add", "."])
    try git(["commit", "--quiet", "-m", "first"])
    let folder = root.appending(path: "cloned site")
    try SiteSource.clone(" \(origin.path)\n", into: folder)
    #expect(FileManager.default.fileExists(atPath: folder.appending(path: "index.html").path))
    #expect(throws: SiteProblem.self) { try SiteSource.clone(origin.path, into: folder) }
    for address in ["", "--upload-pack=touch x", "a\nb"] {
      #expect(throws: SiteProblem.self) {
        try SiteSource.clone(address, into: root.appending(path: "never"))
      }
    }
    #expect(throws: ToolFailure.self) {
      try SiteSource.clone(root.appending(path: "missing").path, into: root.appending(path: "x"))
    }
  }

  @Test func writesConnectionValuesIntoANewSite() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    try """
    APP_URL=http://localhost
    DB_CONNECTION=sqlite
    # DB_HOST=127.0.0.1
    #DB_PORT=3306
    OTHER=1

    """.write(to: root.appending(path: ".env"), atomically: true, encoding: .utf8)
    try """
    define( 'DB_NAME', 'database_name_here' );
    define( 'DB_USER', 'username_here' );
    define( 'DB_PASSWORD', 'password_here' );
    define( 'DB_HOST', 'localhost' );
    define( 'AUTH_KEY', 'put your unique phrase here' );
    define( 'NONCE_KEY', 'put your unique phrase here' );

    """.write(to: root.appending(path: "wp-config-sample.php"), atomically: true, encoding: .utf8)
    try SiteSource.configure(
      root, address: "https://shop.local",
      lines: Connections.database(.mysql, port: 3306, name: "shop") + ["REDIS_PORT=6379"],
      database: ("shop", "root", 3306))
    #expect(
      try String(contentsOf: root.appending(path: ".env"), encoding: .utf8) == """
        APP_URL=https://shop.local
        DB_CONNECTION=mysql
        DB_HOST=127.0.0.1
        DB_PORT=3306
        OTHER=1

        """)
    let config = try String(contentsOf: root.appending(path: "wp-config.php"), encoding: .utf8)
    #expect(config.contains("'DB_NAME', 'shop'") && config.contains("'DB_USER', 'root'"))
    #expect(config.contains("'DB_PASSWORD', ''") && config.contains("'127.0.0.1:3306'"))
    #expect(!config.contains("put your unique phrase here"))
    let keys = config.split(separator: "\n").suffix(2)
    #expect(keys.first != keys.last?.replacing("NONCE_KEY", with: "AUTH_KEY"))
  }
  @Test func aWordPressSiteThatExistsGetsItsDatabaseLinesReplaced() throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appending(path: "w p \(UUID().uuidString.prefix(8))")
    defer { try? files.removeItem(at: root) }
    try files.createDirectory(at: root, withIntermediateDirectories: true)
    let config = root.appending(path: "wp-config.php")
    let before = """
      <?php
      define('DB_NAME', "old");
      define( 'DB_USER', 'someone' );
      define( 'DB_PASSWORD', 'secret);' );
      // define( 'WP_DEBUG', true );
      define( 'AUTH_KEY', 'kept' );

      """
    try before.write(to: config, atomically: true, encoding: .utf8)
    try SiteSource.setDatabase(
      ("it's", "root", 3307), inWordPressAt: root, copyNamed: "wp-config.php.before")
    let after = try String(contentsOf: config, encoding: .utf8)
    #expect(
      after == """
        <?php
        define( 'DB_NAME', 'it\\'s' );
        define( 'DB_USER', 'root' );
        define( 'DB_PASSWORD', '' );
        // define( 'WP_DEBUG', true );
        define( 'AUTH_KEY', 'kept' );

        """)
    #expect(
      try String(contentsOf: root.appending(path: "wp-config.php.before"), encoding: .utf8)
        == before)
    #expect(throws: (any Error).self) {
      try SiteSource.setDatabase(
        ("a", "b", 1), inWordPressAt: root.appending(path: "none"), copyNamed: "c")
    }
  }

}
