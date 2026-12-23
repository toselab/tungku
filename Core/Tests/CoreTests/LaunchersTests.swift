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
          == "PHP 5.6 is not installed here: using \(newest).\n1")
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
    if built.installed("mongodb") != nil {
      let shell = folder.appending(path: "mongosh")
      let version = try Tool.run(shell.path, ["--version"], environment: ["HOME": root.path])
      #expect(version.contains("."))
      let settings = try String(
        contentsOf: root.appending(path: ".mongodb/mongosh/config"), encoding: .utf8)
      #expect(settings.contains("\"enableTelemetry\":false"))
      #expect(
        try String(contentsOf: shell, encoding: .utf8)
          .hasSuffix("\"${@:-mongodb://127.0.0.1:16999}\"\n"))
    }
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
