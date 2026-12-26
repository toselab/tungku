import Foundation
import Testing

@testable import Core

@Suite struct LaunchersTests {
  @Test func quotesForTheShell() {
    #expect(Launchers.quoted("a b") == "'a b'")
    #expect(Launchers.quoted("it's") == "'it'\\''s'")
  }

  @Test(.enabled(if: builtPrograms?.installed("php") != nil))
  func phpInTerminalIsOursWithTheSameSettingsAsTheSites() throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appending(path: "c l \(UUID().uuidString.prefix(8))")
    defer { try? files.removeItem(at: root) }
    try files.createDirectory(at: root, withIntermediateDirectories: true)
    try files.createSymbolicLink(
      at: root.appending(path: "programs"),
      withDestinationURL: try #require(builtPrograms).programs)
    let locations = Locations(root: root)
    let written = try Launchers.write(in: locations)
    let lines = PHP.lines(in: locations).keys.sorted()
    let suffixes = [""] + lines
    let hasComposer = locations.installed("composer") != nil
    #expect(
      written.filter { $0.hasPrefix("php") || $0.hasPrefix("composer") }
        == (suffixes.map { "php\($0)" } + (hasComposer ? suffixes.map { "composer\($0)" } : []))
        .sorted())
    let folder = Launchers.folder(in: locations)
    if hasComposer, let oldest = lines.first {
      let said = try Tool.run(
        "/usr/bin/env",
        [
          "COMPOSER_HOME=\(root.appending(path: "composer home").path)",
          folder.appending(path: "composer\(oldest)").path, "--version", "--no-ansi",
        ])
      #expect(said.hasPrefix("Composer version "))
      #expect(said.contains("PHP version \(oldest)."))
    }
    let code =
      "echo PHP_MAJOR_VERSION, '.', PHP_MINOR_VERSION, ' ', (int) extension_loaded('redis');"
    for line in lines {
      #expect(try Tool.run(folder.appending(path: "php\(line)").path, ["-r", code]) == "\(line) 1")
    }
    let newest = try #require(lines.last)
    #expect(try Tool.run(folder.appending(path: "php").path, ["-r", code]) == "\(newest) 1")
    let child =
      "passthru(escapeshellarg(PHP_BINARY) . ' -r ' . escapeshellarg("
      + "'echo (int) extension_loaded(\"redis\"), ini_get(\"memory_limit\");'));"
    for line in lines {
      let said = try Tool.run(folder.appending(path: "php\(line)").path, ["-r", child])
      #expect(said == "1512M", "a PHP started by PHP \(line)")
    }
    let key = """
      $key = openssl_pkey_new();
      $request = openssl_csr_new(['commonName' => 'a.local'], $key, ['req_extensions' => 'v3_req']);
      $signed = openssl_csr_sign($request, null, $key, 1, ['x509_extensions' => 'v3_ca']);
      echo openssl_pkey_get_details($key)['bits'], ' ';
      echo openssl_x509_parse($signed)['extensions']['basicConstraints'] ?? '', ' ';
      echo implode(',', array_keys(openssl_x509_parse($signed)['subject']));
      """
    for line in lines {
      let made = try Tool.run(folder.appending(path: "php\(line)").path, ["-r", key])
      #expect(made == "2048 CA:TRUE CN", "PHP \(line)")
    }
    let forked = """
      $pid = pcntl_fork();
      if ($pid === 0) { new PDO('sqlite::memory:'); exit(0); }
      pcntl_waitpid($pid, $status);
      echo (int) pcntl_wifsignaled($status);
      """
    for line in lines {
      let crashed = try (0..<20).map { _ in
        try Tool.run(folder.appending(path: "php\(line)").path, ["-r", forked])
      }
      #expect(crashed.allSatisfy { $0 == "0" }, "PHP \(line): \(crashed)")
      let program = try #require(PHP.lines(in: locations)[line])
      let server = PHP.command(program, line: line, port: 1, locations: locations)
      #expect(server.environment["OS_ACTIVITY_MODE"] == "disable")
      #expect(server.environment["PATH"]?.hasPrefix("\(folder.path):/usr/bin:") == true)
      #expect(
        server.environment["OPENSSL_CONF"]
          == PHP.instance(of: line, in: locations).appending(path: PHP.keySettings).path)
    }
    if let oldest = lines.first, oldest != newest {
      let site = root.appending(path: "Sites/it's a site")
      let versioned = root.appending(path: "Sites/by file/deep")
      for made in [site.appending(path: "app"), versioned] {
        try files.createDirectory(at: made, withIntermediateDirectories: true)
      }
      try SiteStore(folder: root.appending(path: "sites")).save(
        Site(name: "ct-launch", folder: site, php: oldest))
      try "\(oldest).99\r\n".write(
        to: versioned.deletingLastPathComponent().appending(path: ".php-version"),
        atomically: true, encoding: .utf8)
      let unknown = root.appending(path: "Sites/unknown")
      try files.createDirectory(at: unknown, withIntermediateDirectories: true)
      try "5.6\n".write(
        to: unknown.appending(path: ".php-version"), atomically: true, encoding: .utf8)
      try Launchers.write(in: locations)
      let php = folder.appending(path: "php").path
      #expect(
        try Tool.run("/bin/sh", ["-c", "\"$0\" -r 'echo 1;' 2>&1", php], in: unknown)
          .hasSuffix(
            "/Sites/unknown/.php-version asks for 5.6, which no installed PHP answers: "
              + "using \(newest).\n1"))
      try "".write(to: unknown.appending(path: ".php-version"), atomically: true, encoding: .utf8)
      #expect(try Tool.run(php, ["-r", "echo 1;"], in: unknown) == "1")
      #expect(try Tool.run(php, ["-r", code], in: site.appending(path: "app")) == "\(oldest) 1")
      #expect(try Tool.run(php, ["-r", code], in: versioned) == "\(oldest) 1")
      #expect(try Tool.run(php, ["-r", code], in: root) == "\(newest) 1")
    }
    var options = PHPOptions()
    (options.memoryMegabytes, options.usesXdebug, options.showsErrors) = (1024, true, false)
    try Launchers.write(in: locations, options: options)
    let asked =
      "echo ini_get('memory_limit'), (int) extension_loaded('xdebug'), ini_get('display_errors'),"
      + " ' ', ini_get('opcache.interned_strings_buffer');"
    #expect(try Tool.run(folder.appending(path: "php").path, ["-r", asked]) == "1024M1 32")
    options.set("redis", on: false, in: newest)
    options.set("opcache", on: false, in: newest)
    #expect(!options.uses("redis", in: newest) && options.uses("apcu", in: newest))
    try "memory_limit = 3G\n".write(
      to: PHP.extraSettings(of: newest, in: locations), atomically: true, encoding: .utf8)
    try Launchers.write(in: locations, options: options)
    let switched =
      "echo ini_get('memory_limit'), (int) extension_loaded('redis'), "
      + "(int) extension_loaded('apcu'), (int) ini_get('opcache.enable');"
    let hasAPCu = PHP.lines(in: locations)[newest].map(PHP.loadable)?.contains("apcu") == true
    #expect(
      try Tool.run(folder.appending(path: "php\(newest)").path, ["-r", switched])
        == "3G0\(hasAPCu ? 1 : 0)0")
    options.set("redis", on: true, in: newest)
    options.set("opcache", on: true, in: newest)
    #expect(options.extensionsOff == nil)
    #expect(!options.uses("pcov", in: newest))
    options.set("pcov", on: true, in: newest)
    #expect(options.uses("pcov", in: newest) && !options.uses("pcov", in: "0.0"))
    #expect(options.extensionsOn == [newest: ["pcov"]] && options.extensionsOff == nil)
    options.set("pcov", on: false, in: newest)
    #expect(options.extensionsOn == nil && !options.uses("pcov", in: newest))
  }

  @Test func regularExpressionsRunWithoutTheirJITWhereItCrashes() throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appending(path: "c j \(UUID().uuidString.prefix(8))")
    defer { try? files.removeItem(at: root) }
    let locations = Locations(root: root)
    let versions = ["7.4.33", "8.2.37", "8.3.38", "8.4.29", "8.5.14", "8.6.1"]
    for version in versions {
      try files.createDirectory(
        at: locations.programs.appending(path: "php-\(version)"), withIntermediateDirectories: true)
    }
    let write = {
      try Launchers.write(in: locations)
      for (line, program) in PHP.lines(in: locations) {
        _ = try PHP.write(
          program, line: line, port: 16999, locations: locations, options: PHPOptions())
      }
    }
    try write()
    for line in PHP.lines(in: locations).keys {
      for name in ["php.ini", "php-cli.ini"] {
        let file = PHP.instance(of: line, in: locations).appending(path: name)
        let isOff = try String(contentsOf: file, encoding: .utf8).contains("\npcre.jit = 0\n")
        #expect(isOff == !["7.4", "8.2"].contains(line), "\(line) \(name)")
      }
    }
    try "pcre.jit = 1\n".write(
      to: PHP.extraSettings(of: "8.5", in: locations), atomically: true, encoding: .utf8)
    try write()
    let settings = try String(
      contentsOf: PHP.instance(of: "8.5", in: locations).appending(path: "php.ini"), encoding: .utf8
    )
    let own = try #require(settings.range(of: "pcre.jit = 1"))
    let ours = try #require(settings.range(of: "pcre.jit = 0"))
    #expect(ours.upperBound < own.lowerBound)
  }

  @Test(.enabled(if: builtPrograms.map(PHP.lines)?["8.5"] != nil))
  func anOrdinaryPatternOverManyStringsDoesNotCrashPHP() throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appending(path: "c j \(UUID().uuidString.prefix(8))")
    defer { try? files.removeItem(at: root) }
    try files.createDirectory(at: root, withIntermediateDirectories: true)
    try files.createSymbolicLink(
      at: root.appending(path: "programs"),
      withDestinationURL: try #require(builtPrograms).programs)
    let locations = Locations(root: root)
    try Launchers.write(in: locations)
    let script = """
      $c = FFI::cdef('void *signal(int, void *); void *dlsym(void *, const char *);');
      $out = $c->dlsym($c->cast('void *', -2), '_exit');
      $c->signal(11, $out);
      $c->signal(10, $out);
      ini_set('memory_limit', '-1');
      foreach ([7, 39, 103, 231, 1255] as $len) {
        for ($i = 0, $n = intdiv(12000000, $len + 25); $i < $n; $i++) {
          $keep[] = $s = str_pad(' .' . $i, $len, 'a');
          preg_replace('/([\\>\\+\\~\\s]{1})([\\.]{1})([^\\>\\+\\~\\s]*)/si', '\\\\1*.\\\\3', $s);
        }
      }
      echo 'ok';
      """
    let php = Launchers.folder(in: locations).appending(path: "php8.5").path
    #expect(try Tool.run(php, ["-r", script]) == "ok")
  }

  @Test func nodeFollowsTheNamesAVersionFileMayUse() throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appending(path: "l n \(UUID().uuidString.prefix(8))")
    defer { try? files.removeItem(at: root) }
    let locations = Locations(root: root)
    for (version, name) in [("26.1.0", nil), ("24.24.0", "Krypton"), ("22.24.0", "Jod")] {
      let program = locations.programs.appending(path: "node-\(version)")
      for folder in ["bin", "include/node"] {
        try files.createDirectory(
          at: program.appending(path: folder), withIntermediateDirectories: true)
      }
      let node = program.appending(path: "bin/node")
      try "#!/bin/sh\necho \(version)\n".write(to: node, atomically: true, encoding: .utf8)
      try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: node.path)
      try
        (name.map {
          "#define NODE_VERSION_IS_LTS 1\n#define NODE_VERSION_LTS_CODENAME \"\($0)\"\n"
        } ?? "#define NODE_VERSION_IS_LTS 0\n#define NODE_VERSION_LTS_CODENAME \"\"\n")
        .write(
          to: program.appending(path: "include/node/node_version.h"), atomically: true,
          encoding: .utf8)
    }
    _ = try Launchers.write(in: locations)
    let project = root.appending(path: "project/src")
    try files.createDirectory(at: project, withIntermediateDirectories: true)
    let node = Launchers.folder(in: locations).appending(path: "node").path
    let run = { (file: String, text: String) in
      let file = project.deletingLastPathComponent().appending(path: file)
      try text.write(to: file, atomically: true, encoding: .utf8)
      defer { try? files.removeItem(at: file) }
      return try Tool.run(
        "/bin/sh", ["-c", "cd \"$1\" && exec \"$2\" 2>&1", "sh", project.path, node]
      )
      .split(separator: "\n").map(String.init)
    }
    for (text, version) in [
      ("22\n", "22.24.0"), ("v24.1.0", "24.24.0"), ("lts/*\r\n", "24.24.0"), ("lts/jod", "22.24.0"),
      ("node\n", "26.1.0"), ("# ours\n\n lts/krypton # the server's\n", "24.24.0"),
    ] {
      #expect(try run(".nvmrc", text) == [version], "\(text)")
      #expect(try run(".node-version", text) == [version], "\(text)")
      #expect(
        Launchers.nodeLine(askedBy: text, in: locations).map { version.hasPrefix($0) } == true)
    }
    for (text, asked) in [
      ("20.1\n", "20.1"), ("lts/iron", "lts/iron"), (">=18", ">=18"), ("lts/-1", "lts/-1"),
      ("# only a comment", "no version"),
    ] {
      let said = try run(".nvmrc", text)
      #expect(said.last == "26.1.0" && said.count == 2, "\(said)")
      #expect(said.first?.contains(".nvmrc") == true && said.first?.contains(asked) == true)
      #expect(said.first?.hasSuffix("using 26.") == true, "\(said)")
      #expect(Launchers.nodeLine(askedBy: text, in: locations) == nil)
    }
  }

  @Test func noVersionFileMakesALauncherCallItselfOrRunAnotherLineWithoutAWord() throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appending(path: "l v \(UUID().uuidString.prefix(8))")
    defer { try? files.removeItem(at: root) }
    let locations = Locations(root: root)
    let kinds: [(ServiceKind, [String], [String])] = [
      (.python, ["3.15.3", "3.14.2", "3.13.9", "2.7.18"], ["python3", "python", "pip", "pip3"]),
      (.ruby, ["4.0.1", "3.4.6"], ["ruby", "gem", "bundle"]),
      (.php, ["8.6.1", "8.2.29", "7.4.33"], ["php"]),
      (.node, ["26.1.0", "24.2.0"], ["node", "npx"]),
    ]
    for (kind, versions, _) in kinds {
      for version in versions {
        let bin = locations.programs.appending(path: "\(kind.id)-\(version)/bin")
        try files.createDirectory(at: bin, withIntermediateDirectories: true)
        for tool in ["python3", "ruby", "gem", "bundle", "php", "node", "npx"] {
          let file = bin.appending(path: tool)
          try "#!/bin/sh\necho \(version)\n".write(to: file, atomically: true, encoding: .utf8)
          try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }
      }
    }
    let tool = Launchers.global(ofNode: "26", in: locations).appending(path: "bin/nodemon")
    try files.createDirectory(
      at: tool.deletingLastPathComponent(), withIntermediateDirectories: true)
    try "#!/bin/sh\necho nodemon\n".write(to: tool, atomically: true, encoding: .utf8)
    try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
    #expect(try Launchers.write(in: locations).contains("nodemon"))
    let project = root.appending(path: "project")
    try files.createDirectory(at: project, withIntermediateDirectories: true)
    let run = { (kind: ServiceKind, tool: String, text: String) -> [String] in
      let names = Launchers.versionFiles.filter { $0.kind == kind }.map(\.file)
      let file = project.appending(path: names.first ?? ".nvmrc")
      try text.write(to: file, atomically: true, encoding: .utf8)
      defer { try? files.removeItem(at: file) }
      let launcher = Launchers.folder(in: locations).appending(path: tool).path
      let limit = """
        use POSIX; sigprocmask(SIG_SETMASK, POSIX::SigSet->new);
        if ($p = fork) { $SIG{ALRM} = sub { print "did not end\n"; kill 9, $p }; alarm 20; 1 until waitpid($p, 0) == $p; exit !!$? }
        exec {$ARGV[0]} @ARGV
        """
      let script = "cd \"$1\" && exec /usr/bin/perl -e '\(limit)' \"$2\" 2>&1"
      return try Tool.run("/bin/sh", ["-c", script, "sh", project.path, launcher])
        .split(separator: "\n").map(String.init)
    }
    for (kind, _, tools) in kinds {
      let lines = kind.installed(in: locations).map(kind.line)
      for tool in tools {
        for text in ["", "3", "3\n", "\n", "# only", "x", "on3", "mon", ".", "../\(tool)", "3t"] {
          #expect(try run(kind, tool, text).count <= 2, "\(tool) \(text)")
        }
      }
      guard let file = Launchers.versionFiles.first(where: { $0.kind == kind })?.file else {
        continue
      }
      for (text, asked) in [("system", "system"), ("jython-9.9", "jython-9.9"), ("9.9.9", "9.9.9")]
      {
        let said = try run(kind, tools[0], text)
        #expect(said.count == 2 && said[0].hasPrefix("\(project.path)/\(file) asks for \(asked), "))
        #expect(
          said.first?.hasSuffix("no installed \(kind.name) answers: using \(lines[0]).") == true)
        #expect(Launchers.line(askedBy: text, of: kind, among: lines) == nil)
      }
    }
    for (kind, text, version) in [
      (ServiceKind.python, "3", "3.15.3"), (.python, "v3.13", "3.13.9"),
      (.python, "python3.14", "3.14.2"), (.python, "# ours\n\n3.13 # why", "3.13.9"),
      (.python, "2\r\n", "2.7.18"), (.python, "3.14.0rc2", "3.14.2"),
      (.ruby, "ruby-3.4.1", "3.4.6"), (.ruby, "3", "3.4.6"), (.php, "v8.2", "8.2.29"),
      (.php, "php-8.2", "8.2.29"), (.php, "# x\n8.2", "8.2.29"), (.php, "7", "7.4.33"),
      (.php, "8", "8.6.1"), (.php, "8.2.1", "8.2.29"),
    ] {
      let tool = kind == .python ? "python3" : kind.id
      #expect(try run(kind, tool, text) == [version], "\(kind.id) \(text)")
      let lines = kind.installed(in: locations).map(kind.line)
      #expect(
        Launchers.line(askedBy: text, of: kind, among: lines).map { version.hasPrefix($0) } == true)
    }
  }

  @Test(.enabled(if: builtPrograms?.installed("node") != nil))
  func nodeAndNpmInTerminalAreOurs() throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appending(path: "c n \(UUID().uuidString.prefix(8))")
    defer { try? files.removeItem(at: root) }
    try files.createDirectory(at: root, withIntermediateDirectories: true)
    try files.createSymbolicLink(
      at: root.appending(path: "programs"),
      withDestinationURL: try #require(builtPrograms).programs)
    let locations = Locations(root: root)
    let node = try #require(locations.installed("node"))
    let line = ServiceKind.node.line(of: node)
    let written = try Launchers.write(in: locations)
    #expect(Set(["node", "npm", "npx", "node\(line)", "npm\(line)"]).isSubset(of: written))
    let folder = Launchers.folder(in: locations)
    let version = try Tool.run(
      folder.appending(path: "node").path, ["-p", "process.version + ' ' + process.execPath"])
    #expect(version.trimmingCharacters(in: .newlines).hasPrefix("v\(node.version) "))
    #expect(version.contains("/programs/node-\(node.version)/bin/node"))
    let trusted = { (own: [String: String]) in
      try Tool.run(
        folder.appending(path: "node").path, ["-p", "process.env.NODE_EXTRA_CA_CERTS"],
        environment: own
      ).trimmingCharacters(in: .newlines)
    }
    #expect(try trusted([:]) == "undefined")
    let authority = CertificateAuthority(folder: root.appending(path: "certs"))
    try authority.create(named: "Launchers Test")
    #expect(try trusted([:]) == authority.certificate.path)
    #expect(try trusted(["NODE_EXTRA_CA_CERTS": "/their/own.pem"]) == "/their/own.pem")
    let package = root.appending(path: "a package")
    try files.createDirectory(at: package, withIntermediateDirectories: true)
    try """
    {"name": "hello-global", "version": "1.0.0", "bin": {"hello-global": "cli.js"},
     "scripts": {"which": "node -p process.version"}}
    """.write(to: package.appending(path: "package.json"), atomically: true, encoding: .utf8)
    try "#!/usr/bin/env node\nconsole.log('global on ' + process.version)\n".write(
      to: package.appending(path: "cli.js"), atomically: true, encoding: .utf8)
    try files.setAttributes(
      [.posixPermissions: 0o755], ofItemAtPath: package.appending(path: "cli.js").path)
    let npm = { (words: [String]) in
      try Tool.run(
        "/usr/bin/env",
        [
          "PATH=/usr/bin:/bin", "npm_config_cache=\(root.appending(path: "cache").path)",
          "npm_config_update_notifier=false", folder.appending(path: words[0]).path,
        ] + words.dropFirst())
    }
    let ran = try npm(["npm\(line)", "--prefix", package.path, "run", "--silent", "which"])
    #expect(ran.trimmingCharacters(in: .newlines) == "v\(node.version)")
    _ = try npm([
      "npm", "install", "--global", "--offline", "--no-audit", "--no-fund", package.path,
    ])
    let global = Launchers.global(ofNode: line, in: locations)
    #expect(files.fileExists(atPath: global.appending(path: "bin/hello-global").path))
    #expect(try npm(["npm", "root", "--global"]).hasPrefix(global.path))
    let hello = folder.appending(path: "hello-global").path
    #expect(try Tool.run(hello, []) == "global on v\(node.version)\n")
    #expect(try Launchers.write(in: locations).contains("hello-global"))
    #expect(try Tool.run(hello, []) == "global on v\(node.version)\n")
    #expect(!files.fileExists(atPath: node.directory.appending(path: "bin/hello-global").path))
  }

  @Test(
    .enabled(if: ServiceKind.runtimes.contains { builtPrograms?.installed($0.kind.id) != nil }))
  func theOtherLanguagesAnswerFromTheirLaunchers() throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appending(path: "c r \(UUID().uuidString.prefix(8))")
    defer { try? files.removeItem(at: root) }
    try files.createDirectory(at: root, withIntermediateDirectories: true)
    try files.createSymbolicLink(
      at: root.appending(path: "programs"),
      withDestinationURL: try #require(builtPrograms).programs)
    let locations = Locations(root: root)
    let written = try Launchers.write(in: locations)
    let folder = Launchers.folder(in: locations)
    let release =
      "{ok, V} = file:read_file(filename:join([code:root_dir(), \"releases\", "
      + "erlang:system_info(otp_release), \"OTP_VERSION\"])), io:put_chars(V), halt()."
    let asks = [
      "go": ["version"], "java": ["-version"], "dotnet": ["--version"], "rust": ["--version"],
      "erlang": ["-noshell", "-eval", release],
    ]
    for runtime in ServiceKind.runtimes {
      guard let program = locations.installed(runtime.kind.id) else { continue }
      let first = (runtime.commands[0] as NSString).lastPathComponent
      #expect(written.contains(first))
      let said = try Tool.run(
        "/usr/bin/env",
        [
          "HOME=\(root.path)", "PATH=/usr/bin:/bin", "DOTNET_CLI_HOME=\(root.path)",
          "DOTNET_NOLOGO=1", folder.appending(path: first).path,
        ] + (asks[runtime.kind.id] ?? ["--version"]))
      let known = program.version.split(separator: ".").prefix(2).joined(separator: ".")
      #expect(said.contains(known), "\(runtime.kind.id) said \(said)")
    }
    if locations.installed("go") != nil {
      let counts = root.appending(path: "Library/Application Support/go/telemetry")
      #expect(try files.contentsOfDirectory(atPath: counts.path) == ["mode"])
      #expect(try String(contentsOf: counts.appending(path: "mode"), encoding: .utf8) == "off\n")
    }
  }

  @Test(
    .enabled(if: ["python", "ruby"].allSatisfy { builtPrograms?.allInstalled($0).count == 2 }))
  func pythonAndRubyFollowAProjectsVersionFileAndKeepPackagesApart() throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appending(path: "c v \(UUID().uuidString.prefix(8))")
    defer { try? files.removeItem(at: root) }
    let project = root.appending(path: "project")
    try files.createDirectory(at: project, withIntermediateDirectories: true)
    try files.createSymbolicLink(
      at: root.appending(path: "programs"),
      withDestinationURL: try #require(builtPrograms).programs)
    let locations = Locations(root: root)
    try Launchers.write(in: locations)
    let folder = Launchers.folder(in: locations)
    let run = { (tool: String, arguments: [String]) in
      try Tool.run(
        "/usr/bin/env",
        ["HOME=\(root.path)", "PATH=/usr/bin:/bin", folder.appending(path: tool).path] + arguments,
        in: project)
    }
    for (kind, tool, file) in [
      (ServiceKind.python, "python3", ".python-version"), (.ruby, "ruby", ".ruby-version"),
    ] {
      let lines = kind.installed(in: locations)
      #expect(try run(tool, ["--version"]).contains(lines[0].version))
      try "\(lines[1].version)\n".write(
        to: project.appending(path: file), atomically: true, encoding: .utf8)
      #expect(try run(tool, ["--version"]).contains(lines[1].version))
      try files.removeItem(at: project.appending(path: file))
    }
    #expect {
      try run("pip3", ["install", "--no-index", "not-a-package"])
    } throws: { error in
      error.localizedDescription.contains("virtual environment")
    }

    let ruby = try #require(ServiceKind.ruby.installed(in: locations).first)
    let line = ServiceKind.ruby.line(of: ruby)
    let gems = Launchers.gems(of: line, in: locations)
    #expect(try run("ruby", ["-e", "print Gem.dir"]) == gems.path)
    try files.createDirectory(at: gems.appending(path: "bin"), withIntermediateDirectories: true)
    for name in ["first", "second"] {
      try "puts 'the \(name) command of a gem'\n".write(
        to: gems.appending(path: "bin/\(name)-tool"), atomically: true, encoding: .utf8)
      if name == "first" {
        #expect(try Launchers.write(in: locations).contains("first-tool"))
      } else {
        _ = try run("gem", ["--version"])
      }
      #expect(try run("\(name)-tool", []).contains("the \(name) command"))
    }
    #expect(try Launchers.write(in: locations).contains("second-tool"))
  }

  @Test(.enabled(if: builtPrograms?.installed("valkey") != nil))
  func clientsInTerminalPointAtOurServers() throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appending(path: "c l \(UUID().uuidString.prefix(8))")
    defer { try? files.removeItem(at: root) }
    try files.createDirectory(at: root, withIntermediateDirectories: true)
    let built = try #require(builtPrograms)
    let clients = ServiceKind.all.flatMap { kind in
      kind.installed(in: built).map { ClientTarget(kind: kind, program: $0, port: 16999) }
    }
    let written = try Launchers.write(
      in: Locations(root: root), clients: clients, command: ("tool", ["/bin/echo", "a b"]))
    let folder = Launchers.folder(in: Locations(root: root))
    #expect(written.contains("valkey-cli") && written.contains("valkey-cli9"))
    #expect(try Tool.run(folder.appending(path: "valkey-cli").path, ["--version"]).contains("9."))
    #expect(try Tool.run(folder.appending(path: "tool").path, ["c"]) == "a b c\n")
    let script = try String(contentsOf: folder.appending(path: "valkey-cli"), encoding: .utf8)
    #expect(script.hasSuffix("/bin/valkey-cli' -p 16999 \"$@\"\n"))
    for (tool, kind) in [("psql", "postgresql"), ("mysql", "mysql"), ("mariadb", "mariadb")]
    where built.installed(kind) != nil {
      #expect(try Tool.run(folder.appending(path: tool).path, ["--version"]).contains(tool))
    }
    if let mongodb = built.installed("mongodb") {
      let shell = folder.appending(path: "mongosh")
      let version = try Tool.run(shell.path, ["--version"], environment: ["HOME": root.path])
      #expect(version.contains("."))
      let settings = try String(
        contentsOf: root.appending(path: ".mongodb/mongosh/config"), encoding: .utf8)
      #expect(settings.contains("\"enableTelemetry\":false"))
      #expect(
        try String(
          contentsOf: folder.appending(path: "mongosh\(mongodb.majorVersion)"), encoding: .utf8
        )
        .hasSuffix("${o:+\"$o\"} \"$@\"\n"))
    }
  }

  @Test func mongoshGoesToOurServerUnlessItsWordsNameAnother() throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appending(path: "m g \(UUID().uuidString.prefix(8))")
    defer { try? files.removeItem(at: root) }
    let program = root.appending(path: "programs/mongodb-8.0.40")
    try files.createDirectory(
      at: program.appending(path: "bin"), withIntermediateDirectories: true)
    let shell = program.appending(path: "bin/mongosh")
    try "#!/bin/sh\nprintf '%s|' \"$@\"\n".write(to: shell, atomically: true, encoding: .utf8)
    try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: shell.path)
    let target = ClientTarget(
      kind: .mongodb,
      program: InstalledProgram(name: "mongodb", version: "8.0.40", directory: program),
      port: 16999)
    try Launchers.write(in: Locations(root: root), clients: [target])
    let launcher = Launchers.folder(in: Locations(root: root)).appending(path: "mongosh").path
    let run = { (words: [String]) in
      try Tool.run(launcher, words, environment: ["HOME": root.path])
        .split(separator: "|").map(String.init)
    }
    for words in [
      [], ["shop"], ["--eval", "db.a.b/2 ? 'x:y' : 1"], ["--quiet", "shop", "a/b.js"],
      ["--file", "/a/b c.txt"], ["-u", "me", "-p", "a:b/c"], ["--tlsCAFile=/a/b", "shop"],
    ] {
      #expect(try run(words) == ["--port=16999"] + words, "\(words)")
    }
    for words in [
      ["mongodb://db.example.com/x"], ["mongodb+srv://db.example.com"], ["--host", "a", "shop"],
      ["--host=a"], ["shop", "--port", "1"], ["--port=1"], ["--nodb"], ["127.0.0.1:27017"],
      ["--quiet", "db.example.com/shop"], ["--eval", "1", "db.example.com:1/shop"],
    ] {
      #expect(try run(words) == words, "\(words)")
    }
  }

  @Test func aPlainClientFollowsTheFoldersEnvThenWhatAnswersThenTheNewest() throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appending(path: "c p \(UUID().uuidString.prefix(8))")
    defer { try? files.removeItem(at: root) }
    let clients = try [("9.7.4", 17997), ("8.4.13", 17998)].map { version, port in
      let directory = root.appending(path: "programs/mysql-\(version)")
      try files.createDirectory(
        at: directory.appending(path: "bin"), withIntermediateDirectories: true)
      for tool in ["mysql", "mysqldump", "mysqladmin"] {
        let file = directory.appending(path: "bin/\(tool)")
        try "#!/bin/sh\necho \"\(version) $MYSQL_TCP_PORT $*\"\n"
          .write(to: file, atomically: true, encoding: .utf8)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
      }
      return ClientTarget(
        kind: .mysql,
        program: InstalledProgram(name: "mysql", version: version, directory: directory),
        port: port)
    }
    let locations = Locations(root: root)
    let written = try Launchers.write(in: locations, clients: clients)
    #expect(
      Set(["mysql", "mysql9.7", "mysql8.4", "mysqldump", "mysqldump8.4"]).isSubset(of: written))
    let folder = Launchers.folder(in: locations)
    let site = root.appending(path: "Sites/a site/app/Http")
    try files.createDirectory(at: site, withIntermediateDirectories: true)
    let env = root.appending(path: "Sites/a site/.env")
    let asked = { (tool: String, arguments: [String], place: URL) in
      try Tool.run(folder.appending(path: tool).path, arguments, in: place)
    }
    let ours = "--host=127.0.0.1 --port=17998 --user=root"
    try "APP_NAME=a\n#DB_PORT=17997\nDB_PORT=17998\n".write(
      to: env, atomically: true, encoding: .utf8)
    #expect(try asked("mysql", ["-e", "a b"], site) == "8.4.13  \(ours) -e a b\n")
    #expect(try asked("mysqldump", ["shop"], site) == "8.4.13  \(ours) shop\n")
    try "DATABASE_URL=\"mysql://root@127.0.0.1:17998/shop\"\n"
      .write(to: env, atomically: true, encoding: .utf8)
    #expect(try asked("mysql", [], site) == "8.4.13  \(ours)\n")
    try "DB_PORT=179980\n".write(to: env, atomically: true, encoding: .utf8)
    #expect(try asked("mysql", [], site).hasPrefix("9.7.4 "))
    #expect(try asked("mysql", [], root).hasPrefix("9.7.4 "))
    let listener = Process()
    listener.executableURL = URL(filePath: "/usr/bin/nc")
    listener.arguments = ["-lk", "127.0.0.1", "17998"]
    try listener.run()
    defer { listener.terminate() }
    var answered = ""
    for _ in 0..<50 where !answered.hasPrefix("8.4.13 ") {
      usleep(100_000)
      answered = try asked("mysql", [], root)
    }
    #expect(answered.hasPrefix("8.4.13 "), "the newest that answers")
    let file = "--defaults-extra-file=\(root.path)/own file.cnf"
    #expect(try asked("mysqldump8.4", [file, "shop"], root) == "8.4.13 17998 \(file) shop\n")
    #expect(
      try asked("mysql8.4", ["--no-defaults", "-e", "x"], root)
        == "8.4.13  --no-defaults \(ours) -e x\n")
    #expect(
      try asked("mysql8.4", ["--login-path=live"], root) == "8.4.13 17998 --login-path=live\n")
  }

  @Test func checksTheSetup() async throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appending(path: "c l \(UUID().uuidString.prefix(8))")
    defer { try? files.removeItem(at: root) }
    let locations = Locations(root: root)
    let bin = Launchers.folder(in: locations).path
    let check = { (path: String) in
      Setup.checks(
        locations: locations, httpPort: 16491, httpsPort: 16492, appName: "App", path: path)
    }
    #expect(
      check("/usr/bin:\(bin)").map(\.state) == ["Free", "Not trusted yet", "No sites yet", "Ready"])
    #expect(check("/usr/bin").map(\.passed) == [true, false, true, false])
    let unmoved = { (place: String) in
      Setup.checks(
        locations: locations, httpPort: 16491, httpsPort: 16492, appName: "App", path: "",
        place: place
      ).last
    }
    for place in [
      "/Volumes/App/App.app", "/private/var/folders/x/T/AppTranslocation/ID/d/App.app",
      NSHomeDirectory() + "/Downloads/App.app",
    ] {
      #expect(unmoved(place)?.state == "Not moved yet" && unmoved(place)?.needsAttention == true)
    }
    #expect(unmoved("/Applications/App.app")?.title == "Commands in Terminal")
    #expect(unmoved(NSHomeDirectory() + "/Applications/App.app")?.state == "Not set up")
    let blocker = ServiceProcess(
      ServiceCommand(
        executable: URL(filePath: "/usr/bin/nc"), arguments: ["-lk", "127.0.0.1", "16492"],
        log: root.appending(path: "blocker.log")))
    try await blocker.start()
    for _ in 0..<50 where !somethingListens(on: 16492) {
      try await Task.sleep(for: .milliseconds(100))
    }
    let ports = try #require(check("").first)
    #expect(ports.state == "Used by another app" && ports.detail.hasPrefix("Port 16492 is taken."))
    await blocker.stop()
  }
}
