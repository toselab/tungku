import Foundation
import Testing

@testable import Core

@Suite struct WebServerTests {
  let root = FileManager.default.temporaryDirectory
    .appending(path: "c t \(UUID().uuidString.prefix(8))")
  let tag = UUID().uuidString.prefix(6).lowercased()

  func makeSite(_ name: String, says text: String) throws -> Site {
    let folder = root.appending(path: "Sites/\(name) \"quoted\" [v2] * folder")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try text.write(to: folder.appending(path: "index.html"), atomically: true, encoding: .utf8)
    return Site(name: name, folder: folder)
  }

  func withBlocker(on port: Int, _ body: () async throws -> Void) async throws {
    let blocker = ServiceProcess(
      ServiceCommand(
        executable: URL(filePath: "/usr/bin/nc"), arguments: ["-lk", "127.0.0.1", "\(port)"],
        log: root.appending(path: "blocker.log")))
    try await blocker.start()
    for _ in 0..<50 where !somethingListens(on: port) {
      try await Task.sleep(for: .milliseconds(100))
    }
    do {
      try await body()
    } catch {
      await blocker.stop()
      throw error
    }
    await blocker.stop()
  }

  func curl(_ arguments: String...) -> String { curl(with: arguments) }

  func curl(with arguments: [String]) -> String {
    do {
      return try Tool.run("/usr/bin/curl", ["-sS", "-m", "10"] + arguments)
    } catch {
      return "curl failed: \(error.localizedDescription)"
    }
  }

  @Test func aWebRootThatLeadsOutsideTheSitesFolderIsRefused() throws {
    let files = FileManager.default
    defer { try? files.removeItem(at: root) }
    var site = try makeSite("shop", says: "x")
    let outside = root.appending(path: "Sites/shop-private")
    for folder in [outside, site.folder.appending(path: "build/web")] {
      try files.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    for (link, target) in [("inside", "build/web"), ("whole", "."), ("outside", outside.path)] {
      try files.createSymbolicLink(
        atPath: site.folder.appending(path: link).path, withDestinationPath: target)
    }
    let store = SiteStore(folder: root.appending(path: "sites"))
    for proxy in [nil, 4100] {
      site.proxy = proxy
      for inside in ["whole", "inside"] {
        site.webRoot = inside
        try store.save(site)
      }
      var changed = site
      for link in ["outside", "../shop-private"] {
        changed.webRoot = link
        #expect(
          throws: SiteProblem(message: "The public folder is a folder inside the site's folder.")
        ) { try store.save(changed) }
      }
      #expect(store.all() == [site] && site.webRoot == "inside")
    }
  }

  @Test func refusesNamesAndFoldersThatWouldBreakTheConfig() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    var good = try makeSite("shop-2", says: "x")
    #expect(good.problem == nil)
    #expect(Site.isValidName(String(repeating: "a", count: 58)))
    #expect(!Site.isValidName(String(repeating: "a", count: 59)))
    (good.php, good.server, good.proxy) = ("8.4", "nginx", 4100)
    good.environment = ["PORT": "4100", "API_KEY": "secret"]
    good.commands = [SiteCommand(name: "Server", command: "npm start", runs: true)]
    let setup = SiteSetup(of: good)
    #expect(!String(decoding: try JSONEncoder().encode(setup), as: UTF8.self).contains("secret"))
    let again = setup.site(in: URL(filePath: "/other/place"), port: 4105)
    #expect(again.name == "shop-2" && again.php == "8.4" && again.server == "nginx")
    #expect(again.proxy == 4105 && again.environment == ["PORT": "4105", "API_KEY": ""])
    #expect(again.commands == good.commands && again.folder.path == "/other/place")
    (good.php, good.server, good.proxy, good.environment, good.commands) = (nil, nil, nil, nil, nil)
    for name in ["", "Shop", "-shop", "shop-", "sh op", "shop.local", "a\nb", "ünï"] {
      #expect(Site(name: name, folder: good.folder).problem != nil)
    }
    #expect(Site(name: "shop", folder: root.appending(path: "missing")).problem != nil)
    let asking = root.appending(path: "Sites/why?")
    try FileManager.default.createDirectory(at: asking, withIntermediateDirectories: true)
    #expect(Site(name: "shop", folder: asking).problem != nil)
    var extra = good
    extra.extraNames = ["api.shop-2.local"]
    #expect(extra.problem == nil)
    for name in ["api.shop.test", "local", "a b.local", "x\n.local", ".local"] {
      extra.extraNames = [name]
      #expect(extra.problem != nil)
    }
    let store = SiteStore(folder: root.appending(path: "sites"))
    #expect(throws: SiteProblem.self) { try store.save(Site(name: "../x", folder: good.folder)) }
    try store.save(good)
    #expect(store.all() == [good])
    #expect(Apache.quoted("a\"b\\c") == "\"a\\\"b\\\\c\"")
  }

  @Test(.enabled(if: builtPrograms?.installed("httpd") != nil))
  func servesSitesByNameOverHTTPSAndFollowsChanges() async throws {
    let program = try #require(builtPrograms?.installed("httpd"))
    let (http, https) = (16481, 16482)
    let web = WebServer(
      program: program, locations: Locations(root: root), httpPort: http, httpsPort: https,
      authorityName: "Core Tests Local Authority")
    let authority = web.authority.certificate.path
    do {
      var shop = try makeSite("ct-shop-\(tag)", says: "hello from the shop")
      try """
      Require all granted
      Order allow,deny
      Allow from all
      Satisfy Any
      RewriteEngine On
      RewriteRule ^pretty$ index.html [L]

      """.write(
        to: shop.folder.appending(path: ".htaccess"), atomically: true, encoding: .utf8)
      try await web.save(shop)
      try await web.start()
      for _ in 0..<100 {
        if case .running = await web.process.state { break }
        try await Task.sleep(for: .milliseconds(100))
      }
      let secure = "https://\(shop.address):\(https)"
      #expect(curl("--cacert", authority, "\(secure)/") == "hello from the shop")
      #expect(curl("--cacert", authority, "\(secure)/pretty") == "hello from the shop")
      #expect(curl("--cacert", authority, "-I", "\(secure)/").hasPrefix("HTTP/2 200"))
      #expect(
        curl(
          "-o", "/dev/null", "-w", "%{http_code} %{redirect_url}",
          "http://\(shop.address):\(http)/pretty?x=1%20y") == "307 \(secure)/pretty?x=1%20y")
      #expect(
        curl("-L", "--cacert", authority, "http://\(shop.address):\(http)/")
          == "hello from the shop")
      #expect(curl("\(secure)/").hasPrefix("curl failed"))
      #expect(
        curl("-o", "/dev/null", "-w", "%{http_code}", "http://127.0.0.1:\(http)/") == "404")
      if let other = try? Tool.run("/usr/sbin/ipconfig", ["getifaddr", "en0"])
        .trimmingCharacters(in: .whitespacesAndNewlines), !other.isEmpty
      {
        let asAnotherDevice = ["--interface", other, "-o", "/dev/null", "-w", "%{http_code}"]
        #expect(
          curl(
            with: asAnotherDevice + ["-H", "Host: \(shop.address)", "http://127.0.0.1:\(http)/"])
            == "403")
        #expect(
          curl(
            with: asAnotherDevice + [
              "--cacert", authority, "--resolve", "\(shop.address):\(https):127.0.0.1",
              "\(secure)/",
            ]) == "403")

        let overHTTP = ["-H", "Host: \(shop.address)", "http://127.0.0.1:\(http)/"]
        let whereTo = [
          "-4", "-o", "/dev/null", "-w", "%{remote_ip}", "http://\(shop.address):\(http)/",
        ]
        let inTheOtherFamily = [
          "-6", "-o", "/dev/null", "-w", "%{http_code} %{remote_ip}",
          "http://\(shop.address):\(http)/",
        ]
        shop.shared = true
        try await web.save(shop)
        #expect(curl(with: ["--interface", other] + overHTTP) == "hello from the shop")
        #expect(
          curl(
            with: [
              "--interface", other, "--cacert", authority, "--resolve",
              "\(shop.address):\(https):127.0.0.1", "\(secure)/",
            ]) == "hello from the shop")
        #expect(curl(with: ["-o", "/dev/null", "-w", "%{http_code}"] + overHTTP) == "307")
        let certificate = [
          "--interface", other, "-o", "/dev/null", "-w", "%{http_code} %{content_type}", "-H",
          "Host: \(shop.address)", "http://127.0.0.1:\(http)\(WebServer.deviceCertificatePath)",
        ]
        #expect(curl(with: certificate) == "200 application/x-x509-ca-cert")
        let network = LocalNetwork.address()?.map(String.init).joined(separator: ".")
        for _ in 0..<40 where curl(with: whereTo) != network {
          try await Task.sleep(for: .milliseconds(100))
        }
        #expect(curl(with: whereTo) == network)
        #expect(curl(with: inTheOtherFamily).hasPrefix("307 ::1"))

        shop.shared = nil
        try await web.save(shop)
        #expect(curl(with: asAnotherDevice + overHTTP) == "403")
        #expect(curl(with: certificate).hasPrefix("403"))
        #expect(curl(with: Array(certificate.dropFirst(2))).hasPrefix("307"))
        for _ in 0..<40 where curl(with: whereTo) == network {
          try await Task.sleep(for: .milliseconds(100))
        }
        #expect(curl(with: whereTo) == "127.0.0.1")
      }

      let blog = try makeSite("ct-blog-\(tag)", says: "hello from the blog")
      shop.extraNames = ["api.\(shop.address)"]
      try await web.save(blog)
      try await web.save(shop)
      #expect(
        curl("--cacert", authority, "https://\(blog.address):\(https)/") == "hello from the blog")
      #expect(
        curl("--cacert", authority, "https://api.\(shop.address):\(https)/")
          == "hello from the shop")

      var thief = blog
      thief.extraNames = ["api.\(shop.address)"]
      await #expect(throws: SiteProblem.self) { try await web.save(thief) }

      try await web.remove(blog.name)
      #expect(
        curl(
          "-o", "/dev/null", "-w", "%{http_code}", "-H", "Host: \(blog.address)",
          "http://127.0.0.1:\(http)/") == "404")
      #expect(curl("--cacert", authority, "\(secure)/") == "hello from the shop")
    } catch {
      Issue.record(error)
    }
    await web.process.stop(killAfter: .seconds(5))
    #expect(await web.process.state == .stopped)
    #expect(curl("http://127.0.0.1:\(http)/").hasPrefix("curl failed"))
    try? FileManager.default.removeItem(at: root)
  }

  @Test(.enabled(if: builtPrograms?.installed("httpd") != nil))
  func aWorktreeOfASiteAnswersAtItsBranchName() async throws {
    let files = FileManager.default
    let program = try #require(builtPrograms?.installed("httpd"))
    let (http, https) = (16746, 16747)
    let web = WebServer(
      program: program, locations: Locations(root: root), httpPort: http, httpsPort: https,
      authorityName: "Core Tests Local Authority", startedSites: [])
    let authority = web.authority.certificate.path
    do {
      let shop = try makeSite("ct-tree-\(tag)", says: "from the main folder")
      let tree = root.appending(path: "Sites/a tree")
      let kept = shop.folder.appending(path: ".git/worktrees/tree-1")
      for folder in [tree, kept] {
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
      }
      let write = { (text: String, file: URL) in
        try text.write(to: file, atomically: true, encoding: .utf8)
      }
      try write("from the branch", tree.appending(path: "index.html"))
      try write("\(tree.path)/.git\n", kept.appending(path: "gitdir"))
      try write("ref: refs/heads/Feature/New_Login\n", kept.appending(path: "HEAD"))
      #expect(Worktrees.list(of: shop.folder).map(\.branch) == ["Feature/New_Login"])
      #expect(Worktrees.label("Feature/New_Login") == "feature-new-login")
      var own = shop
      own.proxy = 4100
      #expect(Worktrees.sites(of: own, taken: []).isEmpty)
      #expect(Worktrees.sites(of: shop, taken: ["feature-new-login-\(shop.name).local"]).isEmpty)

      try await web.save(shop)
      try await web.start()
      for _ in 0..<100 {
        if case .running = await web.process.state { break }
        try await Task.sleep(for: .milliseconds(100))
      }
      let branch = "feature-new-login.\(shop.address)"
      let ask = { (name: String) in
        self.curl(
          "--cacert", authority, "--resolve", "\(name):\(https):127.0.0.1", "-w", " %{http_code}",
          "https://\(name):\(https)/")
      }
      #expect(ask(branch).hasSuffix(" 503"))
      await web.start(onlySitesNamed: [shop.name])
      #expect(ask(shop.address) == "from the main folder 200")
      #expect(ask(branch) == "from the branch 200")
      #expect(ask("feature-new-login-\(shop.address)") == "from the branch 200")
      try files.removeItem(at: kept)
      try await web.apply()
      #expect(!ask(branch).hasSuffix(" 200"))
    } catch {
      Issue.record(error)
    }
    await web.process.stop(killAfter: .seconds(5))
    #expect(await web.process.state == .stopped)
    try? files.removeItem(at: root)
  }

  @Test(
    .enabled(
      if: builtPrograms?.installed("httpd") != nil && builtPrograms?.installed("php") != nil))
  func runsPHPSitesThroughTheVersionEachSiteAsksFor() async throws {
    let built = try #require(builtPrograms)
    let files = FileManager.default
    try files.createDirectory(at: root, withIntermediateDirectories: true)
    try files.createSymbolicLink(
      at: root.appending(path: "programs"), withDestinationURL: built.programs)
    let locations = Locations(root: root)
    let (http, https, base) = (16485, 16486, 16500)
    let web = WebServer(
      program: try #require(locations.installed("httpd")), locations: locations, httpPort: http,
      httpsPort: https, authorityName: "Core Tests Local Authority", phpBasePort: base,
      phpOptions: {
        var options = PHPOptions()
        options.mysqlSocket = ServiceKind.socket(of: .mysql, port: 16306, in: locations)
        options.uploadMegabytes = 1
        return options
      })
    let lines = PHP.lines(in: locations).keys.sorted()
    let has = PHP.lines(in: locations).mapValues(PHP.loadable)
    do {
      var plain = try makeSite("ct-plain-\(tag)", says: "no php here")
      try "<?php echo 'leak';".write(
        to: plain.folder.appending(path: "source.php"), atomically: true, encoding: .utf8)
      try "SECRET=1".write(
        to: plain.folder.appending(path: ".env"), atomically: true, encoding: .utf8)
      var inner = Site(name: "ct-inner-\(tag)", folder: plain.folder.appending(path: "inner"))
      try files.createDirectory(at: inner.folder, withIntermediateDirectories: true)
      try "<?php echo 'inner ', strlen(file_get_contents('php://input'));".write(
        to: inner.folder.appending(path: "index.php"), atomically: true, encoding: .utf8)
      inner.php = lines.last
      try await web.save(inner)
      try await web.save(plain)
      plain.php = "7.0"
      await #expect(throws: SiteProblem.self) { try await web.save(plain) }

      var sites: [(line: String, site: Site)] = []
      for line in lines {
        var site = try makeSite("ct-php-\(line.replacing(".", with: ""))-\(tag)", says: "static")
        let webRoot = site.folder.appending(path: "public")
        try files.createDirectory(at: webRoot, withIntermediateDirectories: true)
        try """
        <?php
        session_start();
        echo implode(' ', [PHP_VERSION, PHP_SAPI, $_SERVER['REQUEST_URI'],
          $_SERVER['HTTP_AUTHORIZATION'] ?? 'no-auth', date_default_timezone_get(),
          (int) extension_loaded('imagick'), (int) extension_loaded('apcu'),
          (int) (opcache_get_status(false)['opcache_enabled'] ?? false),
          basename(ini_get('pdo_mysql.default_socket'))]);
        """.write(to: webRoot.appending(path: "index.php"), atomically: true, encoding: .utf8)
        try """
        RewriteEngine On
        RewriteCond %{REQUEST_FILENAME} !-f
        RewriteRule ^ index.php [L]
        """.write(to: webRoot.appending(path: ".htaccess"), atomically: true, encoding: .utf8)
        try "memory_limit = 77M\n".write(
          to: webRoot.appending(path: ".user.ini"), atomically: true, encoding: .utf8)
        try "<?php echo ini_get('memory_limit');".write(
          to: webRoot.appending(path: "limit.php"), atomically: true, encoding: .utf8)
        site.webRoot = "public"
        site.php = line
        try await web.save(site)
        sites.append((line, site))
      }
      try await web.start()
      for _ in 0..<100 {
        if case .running = await web.process.state { break }
        try await Task.sleep(for: .milliseconds(100))
      }
      for (line, site) in sites {
        let address = "https://\(site.address):\(https)"
        let answer = curl("-k", "-H", "Authorization: Bearer abc", "\(address)/some/route?x=1")
          .split(separator: " ").map(String.init)
        #expect(answer.first?.hasPrefix("\(line).") == true)
        #expect(
          Array(answer.dropFirst())
            == ["fpm-fcgi", "/some/route?x=1", "Bearer", "abc", TimeZone.current.identifier]
            + ["imagick", "apcu"].map { has[line]?.contains($0) == true ? "1" : "0" }
            + ["1", "mysql-16306.sock"])
        #expect(curl("-k", "\(address)/limit.php") == "77M")
        #expect(curl("-k", "-o", "/dev/null", "-w", "%{http_code}", "\(address)/gone.php") == "200")
        #expect(curl("-k", "-o", "/dev/null", "-w", "%{http_code}", "\(address)/static/") == "200")
        #expect(somethingListens(on: PHP.port(of: line, base: base)))
      }
      let status = { (address: String) in
        curl("-k", "-o", "/dev/null", "-w", "%{http_code}", address)
      }
      let source = "https://\(plain.address):\(https)"
      #expect(status("\(source)/source.php") == "403")
      #expect(status("\(source)/source.PHP") == "403")
      #expect(status("\(source)/.env") == "403")
      #expect(status("\(source)/inner/") == "403")
      let within = "https://\(inner.address):\(https)"
      #expect(curl("-k", "\(within)/") == "inner 0")
      #expect(!curl("-k", "\(within)/index.PHP").contains("<?php"))
      #expect(status("\(within)/.user.ini") == "403")
      try files.createDirectory(
        at: plain.folder.appending(path: "files"), withIntermediateDirectories: true)
      try String(repeating: "body { color: red; }\n", count: 200).write(
        to: plain.folder.appending(path: "files/big.css"), atomically: true, encoding: .utf8)
      try "{}".write(
        to: plain.folder.appending(path: "app.webmanifest"), atomically: true, encoding: .utf8)
      #expect(status("\(source)/files/") == "403", "no listing of a folder")
      let headers = { (address: String) in
        self.curl("-k", "-o", "/dev/null", "-D", "-", "-H", "Accept-Encoding: gzip", address)
          .lowercased()
      }
      let styled = headers("\(source)/files/big.css")
      #expect(styled.contains("content-encoding: gzip"))
      #expect(!styled.contains("content-length\r\n") && !styled.contains("content-length,"))
      #expect(headers("\(within)/").contains("content-encoding: gzip"))
      #expect(
        headers("\(source)/app.webmanifest").contains("content-type: application/manifest+json"))
      try """
      <?php
      header('ETag: "made-by-php"');
      if (($_SERVER['HTTP_IF_NONE_MATCH'] ?? '') === '"made-by-php"') {
        http_response_code(304);
        exit;
      }
      echo str_repeat('a page ', 500);
      """.write(to: inner.folder.appending(path: "tag.php"), atomically: true, encoding: .utf8)
      for address in ["\(source)/files/big.css", "\(within)/tag.php"] {
        let first = headers(address)
        #expect(first.contains("content-encoding: gzip"), "\(first)")
        #expect(!first.contains("x-powered-by"), "\(first)")
        let tag = curl(
          "-k", "--compressed", "-o", "/dev/null", "-w", "%header{etag}", address)
        #expect(tag.count > 2)
        let again = curl(
          "-k", "--compressed", "-o", "/dev/null", "-w", "%{http_code}", "-H",
          "If-None-Match: \(tag)", address)
        #expect(again == "304", "\(address) \(tag)")
      }
      let file = try web.authority.issue(for: plain.names).certificate
      try files.removeItem(at: file)
      _ = try web.authority.issue(for: plain.names, days: 20)
      #expect(!web.authority.isIssued(for: plain.names))
      try await web.renewCertificates()
      #expect(web.authority.isIssued(for: plain.names))
      let renewed = try String(contentsOf: file, encoding: .utf8)
      let shown = curl("-k", "-o", "/dev/null", "-w", "%{certs}", "\(source)/")
      #expect(shown.contains(renewed.trimmingCharacters(in: .whitespacesAndNewlines)))
      try await web.renewCertificates()
      #expect(try String(contentsOf: file, encoding: .utf8) == renewed)
      let large = root.appending(path: "large.bin")
      try Data(count: 2 * 1_048_576).write(to: large)
      let post = { (file: String) in ["-k", "--data-binary", "@\(file)", "\(within)/"] }
      #expect(curl(with: post(large.path) + ["-o", "/dev/null", "-w", "%{http_code}"]) == "413")
      #expect(curl(with: post(plain.folder.appending(path: ".env").path)) == "inner 8")
      let middling = root.appending(path: "middling.bin")
      try Data(count: 100_000).write(to: middling)
      let unsized = post(middling.path) + ["--http1.1", "-H", "Transfer-Encoding: chunked"]
      #expect(curl(with: unsized) == "inner 100000")
      let ownLog = try String(
        contentsOf: locations.logs.appending(path: "site-\(inner.name)-access.log"),
        encoding: .utf8)
      #expect(ownLog.contains(inner.address) && !ownLog.contains(plain.address))

      if let (line, site) = sites.first {
        try await web.remove(site.name)
        #expect(!somethingListens(on: PHP.port(of: line, base: base)))
      }
    } catch {
      Issue.record(error)
    }
    await web.stop()
    #expect(await web.process.state == .stopped)
    for line in lines { #expect(!somethingListens(on: PHP.port(of: line, base: base))) }
    try? files.removeItem(at: root)
  }

  @Test(
    .enabled(
      if: ["httpd", "php", "nginx"].allSatisfy { builtPrograms?.installed($0) != nil }))
  func servesASiteThroughNginxWithItsValuesAndCommands() async throws {
    let built = try #require(builtPrograms)
    let files = FileManager.default
    try files.createDirectory(at: root, withIntermediateDirectories: true)
    try files.createSymbolicLink(
      at: root.appending(path: "programs"), withDestinationURL: built.programs)
    let locations = Locations(root: root)
    let (http, https, nginxPort, base) = (16510, 16511, 16512, 16520)
    let apache = try #require(locations.installed("httpd"))
    let web = WebServer(
      program: apache, locations: locations, httpPort: http, httpsPort: https,
      authorityName: "Core Tests Local Authority", phpBasePort: base,
      nginx: locations.installed("nginx"), nginxPort: nginxPort)
    let line = try #require(PHP.lines(in: locations).keys.sorted().first)
    let greeting = "it's \"quoted\" $x \\ %{y}"
    do {
      var site = try makeSite("ct-ngx-\(tag)", says: "static")
      let webRoot = site.folder.appending(path: "public")
      try files.createDirectory(at: webRoot, withIntermediateDirectories: true)
      try """
      <?php
      echo implode('|', [PHP_MAJOR_VERSION . '.' . PHP_MINOR_VERSION, PHP_SAPI,
        $_SERVER['SERVER_SOFTWARE'], $_SERVER['HTTPS'] ?? 'off', $_SERVER['SERVER_PORT'],
        $_SERVER['REMOTE_ADDR'], $_SERVER['REQUEST_URI'], getenv('CT_GREETING'),
        $_SERVER['HTTP_AUTHORIZATION'] ?? '-']);
      """.write(to: webRoot.appending(path: "index.php"), atomically: true, encoding: .utf8)
      try "Require all denied\n".write(
        to: webRoot.appending(path: ".htaccess"), atomically: true, encoding: .utf8)
      try "plain text".write(
        to: webRoot.appending(path: "hello.txt"), atomically: true, encoding: .utf8)
      try "<?php echo ($_SERVER['PATH_INFO'] ?? '-') . '|' . $_SERVER['SCRIPT_NAME'];".write(
        to: webRoot.appending(path: "info.php"), atomically: true, encoding: .utf8)
      try "<?php error_log('said by ' . $_SERVER['SERVER_NAME']); echo 'said';".write(
        to: webRoot.appending(path: "says.php"), atomically: true, encoding: .utf8)
      try files.createDirectory(
        at: webRoot.appending(path: "dir"), withIntermediateDirectories: true)
      try """
      <?php
      file_put_contents(__DIR__ . '/ticked', implode('|',
        [PHP_MAJOR_VERSION . '.' . PHP_MINOR_VERSION, getenv('CT_GREETING'), getcwd()]));
      sleep(600);
      """.write(to: site.folder.appending(path: "tick.php"), atomically: true, encoding: .utf8)
      site.webRoot = "public"
      site.php = line
      site.server = "nginx"
      site.environment = ["CT_GREETING": greeting]
      site.commands = [SiteCommand(name: "Ticker", command: "php tick.php", runs: true)]
      #expect(site.problem == nil)
      for command in ["", "a; b", "a && b", "a | b", "a $(b)", "a\nb"] {
        var unusable = site
        unusable.commands = [SiteCommand(name: "x", command: command)]
        #expect(unusable.problem != nil)
      }
      var unusable = site
      unusable.environment = ["bad name": "x"]
      #expect(unusable.problem != nil)
      unusable = site
      unusable.rules = "}"
      #expect(unusable.problem != nil)
      unusable = site
      unusable.server = "caddy"
      #expect(unusable.problem != nil)

      let alone = WebServer(
        program: apache, locations: locations, httpPort: http, httpsPort: https,
        authorityName: "Core Tests Local Authority")
      await #expect(throws: SiteProblem(message: "nginx is not installed.")) {
        try await alone.save(site)
      }

      var plain = try makeSite("ct-env-\(tag)", says: "static")
      try "<?php echo getenv('CT_GREETING'), '|', $_SERVER['CT_PORT'] ?? '-';".write(
        to: plain.folder.appending(path: "env.php"), atomically: true, encoding: .utf8)
      try "<?php error_log('said by ' . $_SERVER['SERVER_NAME']); echo 'said';".write(
        to: plain.folder.appending(path: "says.php"), atomically: true, encoding: .utf8)
      plain.php = line
      plain.environment = ["CT_GREETING": greeting, "CT_PORT": "16306"]
      try await web.save(plain)
      try await web.save(site)
      var six = try makeSite("ct-six-\(tag)", says: "static")
      try "<?php echo 'six';".write(
        to: six.folder.appending(path: "index.php"), atomically: true, encoding: .utf8)
      six.proxy = 16516
      six.commands = [SiteCommand(name: "Server", command: "php -S '[::1]:16516'", runs: true)]
      try await web.save(six)
      try Launchers.write(in: locations)
      try await web.start()
      for _ in 0..<100 {
        if case .running = await web.process.state { break }
        try await Task.sleep(for: .milliseconds(100))
      }
      #expect(somethingListens(on: nginxPort))
      let address = "https://\(site.address):\(https)"
      let answer = curl("-k", "-H", "Authorization: Bearer abc", "\(address)/some/route?x=1")
      #expect(
        ["127.0.0.1", "::1"].map {
          "\(line)|fpm-fcgi|nginx|on|\(https)|\($0)|/some/route?x=1|\(greeting)|Bearer abc"
        }.contains(answer), "\(answer)")
      #expect(curl("-k", "\(address)/hello.txt") == "plain text")
      try "{}".write(
        to: webRoot.appending(path: "app.webmanifest"), atomically: true, encoding: .utf8)
      let headers = { (path: String) in
        self.curl(
          "-k", "-o", "/dev/null", "-D", "-", "-H", "Accept-Encoding: gzip", "\(address)\(path)"
        ).lowercased()
      }
      #expect(headers("/app.webmanifest").contains("content-type: application/manifest+json"))
      #expect(headers("/some/route").contains("content-encoding: gzip"))
      #expect(
        curl("-k", "-o", "/dev/null", "-w", "%{http_code}", "\(address)/dir/") == "403",
        "no listing of a folder")
      var overIPv6 = ""
      for _ in 0..<50 where overIPv6 != "six" {
        try await Task.sleep(for: .milliseconds(100))
        overIPv6 = curl("-k", "https://\(six.address):\(https)/")
      }
      #expect(overIPv6 == "six")
      #expect(curl("-k", "\(address)/info.php/extra/path?x=1") == "/extra/path|/info.php")
      #expect(curl("-k", "\(address)/info.php") == "-|/info.php")
      #expect(curl("-k", "-o", "/dev/null", "-w", "%{http_code}", "\(address)/.htaccess") == "403")
      #expect(
        curl("-k", "-o", "/dev/null", "-w", "%{redirect_url}", "\(address)/dir")
          == "\(address)/dir/")
      #expect(
        curl("-o", "/dev/null", "-w", "%{http_code}", "http://\(site.address):\(http)/") == "307")
      #expect(
        curl("-k", "https://\(plain.address):\(https)/env.php") == "\(greeting)|16306")
      for served in [site, plain] {
        #expect(curl("-k", "https://\(served.address):\(https)/says.php") == "said")
        let own = try? String(
          contentsOf: PHP.log(of: served, in: locations.logs), encoding: .utf8)
        #expect(
          own?.contains("said by \(served.address)") == true, "\(served.name): \(own ?? "-")")
        #expect(
          own?.contains("said by") == true && own?.components(separatedBy: "said by").count == 2)
      }

      let ticked = site.folder.appending(path: "ticked")
      for _ in 0..<100 where !files.fileExists(atPath: ticked.path) {
        try await Task.sleep(for: .milliseconds(100))
      }
      #expect(
        (try? String(contentsOf: ticked, encoding: .utf8))
          == "\(line)|\(greeting)|\(Launchers.physical(site.folder))")
      let id = WebServer.commandID(site, try #require(site.commands?.first))
      let pidFile = root.appending(path: "run/command-\(id).pid")
      #expect(files.fileExists(atPath: pidFile.path))
      #expect(files.fileExists(atPath: locations.logs.appending(path: "\(id).log").path))
      await web.start(onlySitesNamed: [plain.name])
      #expect(!files.fileExists(atPath: pidFile.path))
      #expect(curl("-k", "-o", "/dev/null", "-w", "%{http_code}", "\(address)/") == "503")
      #expect(curl("-k", "\(address)/any").contains(">\(site.address) is stopped</h1>"))
      await web.start(onlySitesNamed: [site.name])
      #expect(files.fileExists(atPath: pidFile.path))
      #expect(curl("-k", "-o", "/dev/null", "-w", "%{http_code}", "\(address)/") != "503")

      site.rules = "location / {\n  return 418;\n}"
      site.commands?[0].runs = nil
      try await web.save(site)
      #expect(curl("-k", "-o", "/dev/null", "-w", "%{http_code}", "\(address)/") == "418")
      #expect(!files.fileExists(atPath: pidFile.path))
      for server in ["nginx", nil] {
        var without = site
        (without.name, without.server) = ("ct-gone-\(server ?? "apache")-\(tag)", server)
        try web.store.save(without)
        without.php = "5.0"
        try web.store.save(without)
        await web.start(onlySitesNamed: [site.name, without.name])
        let page = "https://\(without.address):\(https)/"
        #expect(curl("-k", page).contains("<p>PHP 5.0 is not installed.</p>"))
        #expect(curl("-k", "-o", "/dev/null", "-w", "%{http_code}", page) == "503")
        try await web.remove(without.name)
      }
      var broken = site
      broken.rules = "no_such_directive on;"
      await #expect(throws: SiteProblem.self) { try await web.save(broken) }
      #expect(web.store.all().first { $0.name == site.name }?.rules == site.rules)
      #expect(curl("-k", "-o", "/dev/null", "-w", "%{http_code}", "\(address)/") == "418")
    } catch {
      Issue.record(error)
    }
    await web.stop()
    #expect(!somethingListens(on: nginxPort))
    #expect(!somethingListens(on: 16516))
    #expect(!somethingListens(on: PHP.port(of: line, base: base)))
    try? files.removeItem(at: root)
  }

  @Test(
    .enabled(
      if: ["httpd", "php", "nginx"].allSatisfy { builtPrograms?.installed($0) != nil }))
  func aStopDuringAStartLeavesNothingRunning() async throws {
    let built = try #require(builtPrograms)
    let files = FileManager.default
    try files.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? files.removeItem(at: root) }
    try files.createSymbolicLink(
      at: root.appending(path: "programs"), withDestinationURL: built.programs)
    let locations = Locations(root: root)
    let (http, nginxPort, base) = (16530, 16532, 16540)
    let web = WebServer(
      program: try #require(locations.installed("httpd")), locations: locations, httpPort: http,
      httpsPort: 16531, authorityName: "Core Tests Local Authority", phpBasePort: base,
      nginx: locations.installed("nginx"), nginxPort: nginxPort)
    let line = try #require(PHP.lines(in: locations).keys.sorted().last)
    var site = try makeSite("ct-late-\(tag)", says: "x")
    (site.php, site.server) = (line, "nginx")
    try await web.save(site)
    let ports = [http, 16531, nginxPort, PHP.port(of: line, base: base)]
    for wait in [0, 50, 150, 300, 500, 800] {
      let start = Task { try await web.start() }
      try await Task.sleep(for: .milliseconds(wait))
      await web.stop()
      _ = await start.result
      try await Task.sleep(for: .milliseconds(300))
      #expect(ports.filter(somethingListens) == [], "a stop after \(wait) ms")
      await web.stop()
    }
  }

  @Test(
    .enabled(
      if: builtPrograms?.installed("httpd") != nil && builtPrograms?.installed("php") != nil))
  func aFailedStartLeavesNoPHPRunning() async throws {
    let built = try #require(builtPrograms)
    let files = FileManager.default
    try files.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? files.removeItem(at: root) }
    try files.createSymbolicLink(
      at: root.appending(path: "programs"), withDestinationURL: built.programs)
    let locations = Locations(root: root)
    let (http, base) = (16487, 16700)
    let web = WebServer(
      program: try #require(locations.installed("httpd")), locations: locations, httpPort: http,
      httpsPort: 16488, authorityName: "Core Tests Local Authority", phpBasePort: base)
    let line = try #require(PHP.lines(in: locations).keys.sorted().last)
    var site = try makeSite("ct-busy-\(tag)", says: "x")
    site.php = line
    try await withBlocker(on: http) { [site] in
      try await web.save(site)
      await #expect(throws: ServiceError.portInUse(http)) { try await web.start() }
      #expect(!somethingListens(on: PHP.port(of: line, base: base)))
    }
    await web.stop()
  }

  @Test(
    .enabled(
      if: builtPrograms?.installed("httpd") != nil && builtPrograms?.installed("php") != nil))
  func aPHPVersionThatCannotStartLeavesTheOtherSitesServed() async throws {
    let built = try #require(builtPrograms)
    let files = FileManager.default
    try files.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? files.removeItem(at: root) }
    try files.createSymbolicLink(
      at: root.appending(path: "programs"), withDestinationURL: built.programs)
    let locations = Locations(root: root)
    let (http, base) = (16489, 16800)
    let line = try #require(PHP.lines(in: locations).keys.sorted().last)
    let web = WebServer(
      program: try #require(locations.installed("httpd")), locations: locations, httpPort: http,
      httpsPort: 16490, authorityName: "Core Tests Local Authority", phpBasePort: base)
    var dynamic = try makeSite("ct-down-\(tag)", says: "x")
    dynamic.php = line
    let plain = try makeSite("ct-still-\(tag)", says: "still served")
    do {
      try await withBlocker(on: PHP.port(of: line, base: base)) { [dynamic] in
        try await web.save(dynamic)
        await #expect(throws: SiteProblem.self) { try await web.start() }
        for _ in 0..<100 {
          if case .running = await web.process.state { break }
          try await Task.sleep(for: .milliseconds(100))
        }
        await #expect(throws: SiteProblem.self) { try await web.save(plain) }
        #expect(web.store.all().map(\.name).contains(plain.name))
        #expect(
          curl(
            "-k", "--resolve", "\(plain.address):16490:127.0.0.1",
            "https://\(plain.address):16490/") == "still served")
        try await web.start()
      }
    } catch {
      Issue.record(error)
    }
    await web.stop()
    #expect(!somethingListens(on: http))
  }
}
