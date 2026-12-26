import AppKit
import Core
import Foundation
import Testing

@testable import App

@MainActor @Suite(.serialized) struct CombinationTests {
  nonisolated static let repo = URL(filePath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent()
  nonisolated static let dataRoot = repo.appending(path: ".work/run-tests")
  nonisolated static let catalogFolder = repo.appending(path: ".work/run-tests/catalog")
    .resolvingSymlinksInPath()
  nonisolated static let installed = Locations(root: dataRoot)
  nonisolated static let http = 16940
  nonisolated static let https = 16941
  nonisolated static let nginx = 16942
  nonisolated static let phpBase = 16830
  nonisolated static let ports = [
    "httpdPort": http, "httpsPort": https, "nginxPort": nginx, "phpPort": phpBase,
    "valkeyPort": 16943, "redisPort": 16944, "memcachedPort": 16945, "postgresqlPort": 16946,
    "mysqlPort": 16947, "mysql-8_0Port": 16948, "mysql-9_7Port": 16949, "mariadbPort": 16951,
    "mailpitPort": 16952, "pgwebPort": 16953, "meilisearchPort": 16955, "typesensePort": 16957,
    "mongodbPort": 16958, "rustfsPort": 16959, "mariadb-11_4Port": 16961,
    "mariadb-10_11Port": 16962, "postgresql-18Port": 16963, "postgresql-17Port": 16964,
    "postgresql-16Port": 16965, "mongodb-8Port": 16966, "mongodb-7Port": 16967,
  ]
  nonisolated static let testPorts = 16900...16999

  nonisolated static func has(_ kinds: ServiceKind...) -> Bool {
    kinds.allSatisfy { !$0.installed(in: installed).isEmpty }
  }

  struct Failure: Error, CustomStringConvertible {
    let description: String
  }

  func withModel(
    own programs: [String: Int] = [:], catalog: Bool = false,
    _ body: @MainActor (AppModel, URL) async throws -> Void
  ) async throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appending(path: "c t \(UUID().uuidString.prefix(8))")
    try files.createDirectory(at: root, withIntermediateDirectories: true)
    let suite = "combination-tests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer {
      defaults.removePersistentDomain(forName: suite)
      try? files.removeItem(at: root)
    }
    if programs.isEmpty {
      try files.createSymbolicLink(
        at: root.appending(path: "programs"),
        withDestinationURL: Self.dataRoot.appending(path: "programs"))
    } else {
      try files.createDirectory(
        at: root.appending(path: "programs"), withIntermediateDirectories: true)
      for (name, count) in programs {
        for program in Self.installed.allInstalled(name).suffix(count) {
          try files.copyItem(
            at: program.directory,
            to: root.appending(path: "programs/\(program.directory.lastPathComponent)"))
        }
      }
    }
    for (key, port) in Self.ports { defaults.set(port, forKey: key) }
    let model = AppModel(
      defaults: defaults, dataRoot: root, catalogFolder: catalog ? Self.catalogFolder : nil)
    try #require(model.services.allSatisfy { Self.testPorts.contains($0.port) })
    do { try await body(model, root) } catch { Issue.record(error) }
    await model.stopAll()
    let mine = Array(Self.testPorts) + [ServiceKind.mailPagePort(forSMTP: 16952)]
    for _ in 0..<50 where mine.contains(where: somethingListens) {
      try? await Task.sleep(for: .milliseconds(100))
    }
    #expect(mine.filter(somethingListens) == [])
  }

  nonisolated func run(
    _ program: URL, _ arguments: [String], in folder: URL? = nil,
    adding environment: [String: String] = [:]
  ) async throws -> String {
    try await Task.detached {
      let process = Process()
      process.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 }
      let output = Pipe()
      let problems = Pipe()
      process.executableURL = program
      process.arguments = arguments
      process.currentDirectoryURL = folder
      process.standardInput = FileHandle.nullDevice
      process.standardOutput = output
      process.standardError = problems
      try process.run()
      let data = output.fileHandleForReading.readDataToEndOfFile()
      let said = problems.fileHandleForReading.readDataToEndOfFile()
      process.waitUntilExit()
      guard process.terminationStatus == 0 else {
        throw Failure(description: String(decoding: said, as: UTF8.self))
      }
      return String(decoding: data, as: UTF8.self)
    }.value
  }

  nonisolated func curl(_ arguments: [String]) async throws -> String {
    try await run(
      URL(filePath: "/usr/bin/curl"), ["--silent", "--show-error", "--max-time", "20"] + arguments)
  }

  nonisolated func reach(_ root: URL, _ name: String, _ path: String) -> [String] {
    [
      "--cacert", root.appending(path: "certs/authority.pem").path, "--resolve",
      "\(name).local:\(Self.https):127.0.0.1", "https://\(name).local:\(Self.https)\(path)",
    ]
  }

  nonisolated func page(
    _ root: URL, _ name: String, _ path: String = "/", _ more: [String] = []
  ) async throws -> String {
    try await curl(["--fail"] + more + reach(root, name, path))
  }

  nonisolated func status(
    _ root: URL, _ name: String, _ path: String = "/", _ more: [String] = []
  ) async -> String {
    let code = ["--output", "/dev/null", "--write-out", "%{http_code}"]
    do { return try await curl(code + more + reach(root, name, path)) } catch { return "\(error)" }
  }

  func settled(
    _ wanted: String, tries: Int = 100, _ read: @MainActor () async throws -> String
  ) async -> String {
    var said = ""
    for _ in 0..<tries {
      do { said = try await read() } catch { said = "\(error)" }
      if said == wanted { break }
      try? await Task.sleep(for: .milliseconds(100))
    }
    return said
  }

  func awaited<Value>(
    tries: Int = 100, _ read: @MainActor () async throws -> Value,
    until isRight: (Value) -> Bool
  ) async -> Value? {
    var seen: Value?
    for _ in 0..<tries {
      if let value = try? await read() {
        seen = value
        if isRight(value) { break }
      }
      try? await Task.sleep(for: .milliseconds(100))
    }
    return seen
  }

  struct Probe: Decodable {
    let software, version, value, tricky, braces, https, upload, post, memory, inputs, keys: String
    let opcache, apcu, imagick, redis, memcached: Bool
    let body: Int

    var switches: [Bool] { [opcache, apcu, imagick, redis, memcached] }
  }

  nonisolated func probe(
    _ root: URL, _ name: String, _ more: [String] = []
  ) async throws -> Probe {
    try JSONDecoder().decode(
      Probe.self, from: Data(try await page(root, name, "/probe.php", more).utf8))
  }

  func seen(_ root: URL, _ name: String, until isRight: (Probe) -> Bool) async -> Probe? {
    await awaited({ try await probe(root, name) }, until: isRight)
  }

  func lines(of file: URL) throws -> [String] {
    try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map(String.init)
  }

  nonisolated static let probePage = #"""
    <?php
    $status = function_exists('opcache_get_status') ? @opcache_get_status(false) : false;
    header('Content-Type: application/json');
    echo json_encode([
      'software' => $_SERVER['SERVER_SOFTWARE'] ?? '',
      'version' => PHP_MAJOR_VERSION . '.' . PHP_MINOR_VERSION,
      'value' => (string) getenv('CT_VALUE'),
      'tricky' => (string) getenv('CT_TRICKY'),
      'braces' => (string) getenv('CT_BRACES'),
      'https' => $_SERVER['HTTPS'] ?? '',
      'opcache' => is_array($status) && !empty($status['opcache_enabled']),
      'apcu' => extension_loaded('apcu'),
      'imagick' => extension_loaded('imagick'),
      'redis' => extension_loaded('redis'),
      'memcached' => class_exists('Memcached'),
      'upload' => ini_get('upload_max_filesize'),
      'post' => ini_get('post_max_size'),
      'memory' => ini_get('memory_limit'),
      'inputs' => ini_get('max_input_vars'),
      'keys' => (string) @file_get_contents((string) getenv('OPENSSL_CONF')),
      'body' => strlen(file_get_contents('php://input')),
    ]);
    """#

  nonisolated static let workerPage = #"""
    <?php
    echo 'worker ', PHP_MAJOR_VERSION, '.', PHP_MINOR_VERSION, ' ', getenv('CT_VALUE'),
      ' [', getenv('CT_TRICKY'), '] [', getenv('CT_BRACES'), "]\n";
    echo $_SERVER['REQUEST_TIME_FLOAT'], ' ', PHP_BINARY, "\n";
    sleep(900);
    """#

  nonisolated static let connectPage = #"""
    <?php
    $pg = getenv('DB_CONNECTION') === 'pgsql';
    try {
      $pdo = new PDO(
        ($pg ? 'pgsql' : 'mysql') . ':host=' . getenv('DB_HOST') . ';port=' . getenv('DB_PORT')
          . ';dbname=' . getenv('DB_DATABASE'),
        getenv('DB_USERNAME'), (string) getenv('DB_PASSWORD'),
        [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION]);
      $row = $pdo->query($pg ? "SELECT current_database(), current_setting('port')"
        : 'SELECT DATABASE(), @@port')->fetch(PDO::FETCH_NUM);
      echo 'connected ', $row[0], ' ', $row[1];
    } catch (Throwable $e) {
      echo 'failed ', $e->getMessage();
    }
    echo ' ', PHP_MAJOR_VERSION, '.', PHP_MINOR_VERSION, ' ', $_SERVER['SERVER_SOFTWARE'];
    """#

  func changed(_ file: URL) -> Date? {
    (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
  }

  func running(_ service: ServiceModel) async -> Bool {
    if !service.isRunning { await service.toggle() }
    for _ in 0..<900 where service.status == "Starting…" {
      try? await Task.sleep(for: .milliseconds(100))
    }
    return service.status == "Running on port \(service.port)"
  }

  func ask(
    _ server: ServiceModel, _ statement: String, in database: String? = nil
  ) async throws -> String {
    try #require(Self.testPorts.contains(server.port))
    let tools = server.program.directory.appending(path: "bin")
    let port = "\(server.port)"
    let said =
      server.kind == .postgresql
      ? try await run(
        tools.appending(path: "psql"),
        ["-X", "-h", "127.0.0.1", "-p", port, "-U", "postgres", "-d", database ?? "postgres"]
          + ["-Atc", statement])
      : try await run(
        tools.appending(path: server.kind.id),
        ["--no-defaults", "--protocol=TCP", "-h", "127.0.0.1", "-P", port, "-u", "root"]
          + (server.kind == .mariadb ? ["--skip-ssl"] : []) + ["-N", "-e", statement]
          + (database.map { [$0] } ?? []))
    return said.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  func site(_ model: AppModel, _ name: String) -> Site? {
    model.sites.first { $0.name == name }
  }

  func folder(
    _ root: URL, _ name: String, in parent: String = "projects", _ contents: [String: String]
  ) throws -> URL {
    let folder = root.appending(path: "\(parent)/\(name)")
    for (file, text) in contents {
      let target = folder.appending(path: file)
      try FileManager.default.createDirectory(
        at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
      try Data(text.utf8).write(to: target)
    }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
  }

  @Test func everyCommandIsAToolOrIsKeptForThePerson() {
    let commands = Set(
      AppModel.usage.map { row in
        row.words.split(separator: " ").prefix { !$0.hasPrefix("<") && !$0.hasPrefix("[") }
          .joined(separator: " ")
      })
    let tools = Set(MCP.tools.flatMap(\.commands))
    #expect(commands.subtracting(tools).subtracting(AppModel.forPeople) == [])
    #expect(tools.subtracting(commands) == [], "a tool for a command that help does not list")
    #expect(tools.intersection(AppModel.forPeople) == [])
  }

  nonisolated func command(
    _ words: [String], in root: URL, typing: String = ""
  ) async throws -> (status: Int32, said: String, problem: String) {
    let app = try #require(Bundle.main.executableURL)
    return try await Task.detached {
      let process = Process()
      let (output, problems) = (Pipe(), Pipe())
      process.executableURL = app
      process.arguments = ["-dataRoot", root.path, "-command"] + words
      process.environment = ["HOME": NSHomeDirectory(), "PATH": "/usr/bin:/bin"]
      process.currentDirectoryURL = root
      let input = Pipe()
      process.standardInput = input
      (process.standardOutput, process.standardError) = (output, problems)
      try process.run()
      try input.fileHandleForWriting.write(contentsOf: Data(typing.utf8))
      try input.fileHandleForWriting.close()
      let said = output.fileHandleForReading.readDataToEndOfFile()
      let problem = problems.fileHandleForReading.readDataToEndOfFile()
      process.waitUntilExit()
      return (
        process.terminationStatus, String(decoding: said, as: UTF8.self),
        String(decoding: problem, as: UTF8.self)
      )
    }.value
  }

  @Test(.enabled(if: has(.apache)))
  func helpNeverActsAndUnknownWordsAreRefused() async throws {
    try await withModel { model, root in
      func ask(_ words: String...) async -> ControlReply {
        await model.answer(ControlRequest(arguments: words, folder: root.path))
      }
      let shop = try folder(root, "ct-help", ["index.html": "help"])
      #expect(await ask("site", "add", shop.path).status == 0)
      let web = try #require(model.webService)
      #expect(await ask("start", "ct-help").status == 0 && web.isRunning)
      let before = model.sites

      for words in [["site", "remove", "ct-help"], ["stop", "all"], ["site", "name", "ct-help"]] {
        for flag in ["--help", "-h"] {
          let reply = await model.answer(
            ControlRequest(arguments: words + [flag], folder: root.path))
          #expect(reply.status == 0 && reply.text.contains(words[0]), "\(words): \(reply.text)")
          #expect(model.sites == before && web.isRunning, "\(words) \(flag)")
        }
      }
      try #require(model.sites == before && web.isRunning)

      for row in AppModel.usage where !row.words.hasPrefix("help") {
        let verbs = row.words.split(separator: " ").map(String.init)
          .prefix { !$0.hasPrefix("<") && !$0.hasPrefix("[") }
        let answered = await model.answer(
          ControlRequest(arguments: verbs + ["--help"], folder: root.path))
        #expect(answered.status == 0 && answered.text.contains(row.meaning), "\(row.words)")
        let said = try await command(verbs + ["--help"], in: root)
        #expect(said.status == 0 && said.said.contains(row.meaning), "\(row.words)")
        #expect(said.problem.isEmpty, "\(row.words): \(said.problem)")
      }
      #expect(model.sites == before && web.isRunning && !model.quitsByCommand)

      for words in [
        ["site", "remove", "ct-help", "--force"], ["site", "remove", "ct-help", "now"],
        ["stop", "all", "--now"], ["quit", "now"], ["update", "--check"],
        ["logs", "ct-help", "--since", "1"], ["logs", "ct-help", "--filter"],
        ["site", "add", shop.path, "ct-two", "more"], ["site", "name", "ct-help", "--json"],
      ] {
        let reply = await model.answer(ControlRequest(arguments: words, folder: root.path))
        #expect(reply.status == 64, "\(words): \(reply.text)")
        #expect(reply.text.contains(words[0]), "\(words): \(reply.text)")
      }
      #expect(model.sites == before && web.isRunning && !model.quitsByCommand)
      let kept = await ask(
        "site", "commands", "ct-help", "add", "Client", "/bin/sleep", "600", "-h", "--help")
      #expect(kept.text.contains("sleep 600 -h --help"), "\(kept.text)")
    }
  }

  @Test(.enabled(if: has(.apache, .php, .valkey)))
  func anAnswerNeverRepeatsAnEarlierFailureAndSetSaysWhenTheServerStaysDown() async throws {
    try await withModel { model, root in
      func ask(_ words: String...) async -> ControlReply {
        await model.answer(ControlRequest(arguments: words, folder: root.path))
      }
      let shop = try folder(root, "ct-old", ["index.php": "<?php"])
      #expect(await ask("site", "add", shop.path).status == 0)
      let line = try #require(model.phpLines.first)
      for words in [
        ["site", "env", "ct-old"], ["use", "php", line, "--site", "ct-old"], ["update"],
        ["update", "valkey"],
        ["open", "ct-none"],
      ] {
        (model.siteFailure, model.installFailure) = ("OLD FAILURE", "OLD FAILURE")
        let reply = await model.answer(ControlRequest(arguments: words, folder: root.path))
        #expect(!reply.text.contains("OLD FAILURE"), "\(words): \(reply.text)")
        #expect(reply.status == (words[0] == "open" ? 1 : 0), "\(words): \(reply.text)")
      }
      let unknown = await ask("update", "postgres-nothing")
      #expect(unknown.status == 1 && unknown.text.contains("valkey"), "\(unknown.text)")

      #expect(await ask("start", "valkey-9").status == 0)
      let holder = try Waker { _ in false }
      defer { holder.stop() }
      model.defaults.set(Int(holder.port), forKey: "valkeyPort")
      let set = await ask("set", "valkey-9", "memory", "256-mb")
      #expect(set.status == 1 && set.text.contains("in use"), "\(set.text)")
      model.defaults.set(Self.ports["valkeyPort"], forKey: "valkeyPort")
      #expect(await ask("set", "valkey-9", "memory", "none").status == 0)
      let started = await ask("start", "valkey-9")
      #expect(started.status == 0, "\(started.text)")
      let running = await ask("set", "valkey-9", "memory", "1-gb")
      #expect(running.status == 0 && running.text.hasPrefix("memory\t1-gb"), "\(running.text)")
    }
  }

  @Test(.enabled(if: has(.apache, .php)))
  func anAgentsSiteAddAsksBeforeTheProjectsOwnCommandsStart() async throws {
    try await withModel { model, root in
      var asked: [String] = []
      var agrees = false
      model.asksPerson = { _, detail, _ in
        asked.append(detail)
        return agrees
      }
      model.defaults.set(true, forKey: "agentsAllowed")
      func add(_ folder: URL, isAgent: Bool = true) async -> ControlReply {
        await model.answer(
          ControlRequest(
            arguments: ["site", "add", folder.path], folder: root.path, isAgent: isAgent))
      }
      let mark = root.appending(path: "ran").path
      let setup = SiteSetup(
        of: {
          var site = Site(name: "ct-own", folder: root)
          site.commands = [
            SiteCommand(name: "Worker", command: "/usr/bin/touch '\(mark)'", runs: true)
          ]
          return site
        }())
      let own = try folder(
        root, "ct-own",
        [
          "index.html": "own",
          AppModel.setupFile: String(decoding: try JSONEncoder().encode(setup), as: UTF8.self),
        ])
      let detected = try folder(
        root, "ct-found", ["package.json": #"{"scripts": {"dev": "vite"}}"#, "vite.config.js": ""])
      let start = try #require(model.suggestion(for: detected).commands?.first?.command)
      for (project, command) in [(own, "/usr/bin/touch"), (detected, start)] {
        let refused = await add(project)
        #expect(refused.status == 77, "\(refused.text)")
        #expect(asked.last?.contains(command) == true, "\(asked)")
        #expect(asked.last?.contains(project.path) == true, "\(asked)")
      }
      #expect(asked.count == 2 && model.sites.isEmpty)
      #expect(!FileManager.default.fileExists(atPath: mark))

      let plain = try folder(root, "ct-plain", ["index.php": "<?php"])
      #expect(await add(plain).status == 0 && asked.count == 2)
      agrees = true
      #expect(await add(own).text.contains("Worker ended by itself") && asked.count == 3)
      #expect(site(model, "ct-own")?.commands?.count == 1)
      #expect(await add(own).status == 1 && asked.count == 3)
      #expect(await add(detected, isAgent: false).text.contains("The site is added"))
      #expect(site(model, "ct-found") != nil && asked.count == 3)
    }
  }

  @Test(.enabled(if: has(.apache, .php)))
  func aQuestionToThePersonEndsByItselfAndHoldsNothingUp() async throws {
    try await withModel { model, root in
      model.defaults.set(true, forKey: "agentsAllowed")
      let line = try #require(model.phpLines.first)
      let words = ["php", "ini", line, "max_input_vars", "5000"]
      func ask(_ words: [String]) async -> ControlReply {
        await model.answer(ControlRequest(arguments: words, folder: root.path, isAgent: true))
      }
      var (shown, ended) = (0, 0)
      model.asksPerson = { _, _, _ in
        shown += 1
        do { try await Task.sleep(for: .seconds(60)) } catch { ended += 1 }
        return true
      }
      model.questionLimit = .seconds(2)
      let started = ContinuousClock.now
      let first = Task { await ask(words) }
      for _ in 0..<100 where shown == 0 { try await Task.sleep(for: .milliseconds(10)) }
      #expect(await ask(["status"]).status == 0)
      let second = await ask(words)
      #expect(second.status == 75 && second.text.contains("asked this already"), "\(second.text)")
      #expect(ContinuousClock.now - started < .seconds(1.5))
      let reply = await first.value
      #expect(reply.status == 75, "\(reply.text)")
      #expect(reply.text.hasPrefix("The person did not answer within 2 seconds"), "\(reply.text)")
      #expect(shown == 1 && ended == 1 && model.openQuestions.isEmpty)
      #expect(await ask(["php", "ini", line, "max_input_vars"]).text != "max_input_vars = 5000")

      model.questionLimit = .seconds(7)
      let asking =
        #"{"name":"php_settings","_meta":{"progressToken":"t"},"#
        + #""arguments":{"line":"\#(line)","key":"max_input_vars","value":"5000"}}"#
      let calls = [asking, #"{"name":"status"}"#].enumerated().map { id, params in
        #"{"jsonrpc":"2.0","id":\#(id),"method":"tools/call","params":\#(params)}"#
      }
      let said = try await command(["mcp"], in: root, typing: calls.joined(separator: "\n") + "\n")
      let messages = try said.said.split(separator: "\n").map {
        try #require(try JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any])
      }
      #expect(messages.map { $0["id"] as? Int } == [1, nil, 0], "\(said)")
      let status = messages.first?["result"] as? [String: Any]
      #expect((status?["structuredContent"] as? [String: Any])?["sites"] != nil)
      let progress = messages.dropFirst().first?["params"] as? [String: Any]
      #expect(progress?["progressToken"] as? String == "t")
      #expect(progress?["message"] as? String == "Working for 5 seconds")

      model.questionLimit = .seconds(2)
      model.asksPerson = AppModel.ask
      let button = { (title: String) in
        NSApp.windows.compactMap(\.contentView).flatMap { view -> [NSButton] in
          var (views, buttons) = ([view], [NSButton]())
          while let one = views.popLast() {
            views += one.subviews
            if let button = one as? NSButton, button.title == title { buttons.append(button) }
          }
          return buttons
        }.last
      }
      #expect(await ask(words).text.hasPrefix("The person did not answer"))
      for (title, status) in [("Don't Allow", Int32(77)), ("Allow", 0)] {
        model.questionLimit = .seconds(20)
        let asked = Task { await ask(words) }
        for _ in 0..<200 where model.openQuestions.isEmpty {
          try await Task.sleep(for: .milliseconds(10))
        }
        try await Task.sleep(for: .milliseconds(100))
        try #require(button(title)).performClick(nil)
        #expect(await asked.value.status == status, "\(title)")
      }
    }
  }

  @Test(.enabled(if: has(.apache)))
  func theToolsHintsFitWhatAgentsAreRefused() async throws {
    try await withModel { model, root in
      model.defaults.set(true, forKey: "agentsAllowed")
      for key in ["agentsMayRun", "agentsMayCreate", "agentsMayChange", "agentsMayInstall"] {
        model.defaults.set(false, forKey: key)
      }
      for tool in MCP.tools {
        for command in tool.commands {
          let words =
            command.split(separator: " ").map(String.init)
            + (command == "php ext" ? ["on", "x"] : tool.effect == .reads ? [] : ["x", "x", "x"])
          let reply = await model.answer(
            ControlRequest(arguments: words, folder: root.path, isAgent: true))
          #expect((reply.status == 77) == (tool.effect != .reads), "\(words): \(reply.text)")
        }
      }
      let services = model.services.map(\.id)
      let parts = await model.features("no-such-part").text
        .replacing("No such part. Parts: ", with: "").components(separatedBy: ", ")
      let area = try #require(
        MCP.tools.first { $0.name == "features" }?.properties.first?.description)
      for part in parts where !services.contains(part) {
        #expect(area.contains(part), "\(part)")
      }
    }
  }

  @Test(.enabled(if: has(.apache, .valkey)))
  func aFailedStartSaysWhyAndWhatToDoNext() async throws {
    try await withModel { model, root in
      func ask(_ words: String...) async -> ControlReply {
        await model.answer(ControlRequest(arguments: words, folder: root.path))
      }
      let holder = try Waker { _ in false }
      defer { holder.stop() }
      let port = String(holder.port)
      let command = appName.lowercased()
      model.defaults.set(Int(holder.port), forKey: "valkeyPort")
      #expect(await ask("set", "valkey-9", "memory", "256-mb").status == 0)
      let taken = await ask("start", "valkey-9")
      #expect(taken.status == 1 && taken.text.contains("in use"), "\(taken.text)")
      #expect(
        taken.text.contains(
          "Port \(port) is held by \(ProcessInfo.processInfo.processName) (PID \(getpid()))"),
        "\(taken.text)")
      #expect(taken.text.contains("\(command) start valkey-9"), "\(taken.text)")
      let stopped = await ask("stop", "valkey-9")
      #expect(stopped.status == 0 && stopped.text == "Valkey 9: Stopped", "\(stopped.text)")

      let shop = try folder(root, "ct-dies", ["index.html": "dies"])
      #expect(await ask("site", "add", shop.path).status == 0)
      #expect(
        await ask("site", "commands", "ct-dies", "add", "Worker", "/bin/ls /nowhere-at-all").status
          == 1)
      let dead = await ask("restart", "ct-dies")
      #expect(dead.status == 1, "\(dead.text)")
      #expect(dead.text.contains("Worker stopped unexpectedly"), "\(dead.text)")
      #expect(model.faults.contains { $0.id == "site ct-dies" }, "\(model.troubles)")
      #expect(model.menuBarImage.hasSuffix("-attention"))
      #expect(dead.text.contains("nowhere-at-all: No such file or directory"), "\(dead.text)")
      #expect(dead.text.contains(model.logFolder.path), "\(dead.text)")
      #expect(dead.text.contains("\(command) logs ct-dies"), "\(dead.text)")
      #expect(await ask("stop", "ct-dies").status == 0)

      model.defaults.set(Self.ports["valkeyPort"], forKey: "valkeyPort")
      #expect(await ask("set", "valkey-9", "memory", "none").status == 0)
      #expect(await ask("start", "valkey-9").text == "Valkey 9: Running on port 16943")
      #expect(await ask("stop", "valkey-9").status == 0)
      let data = root.appending(path: "services/valkey-9/data/dump.rdb")
      try #require(FileManager.default.fileExists(atPath: data.deletingLastPathComponent().path))
      try Data("not a dump of any version".utf8).write(to: data)
      let ended = await ask("start", "valkey-9")
      #expect(ended.status == 1 && ended.text.contains("Stopped unexpectedly"), "\(ended.text)")
      #expect(ended.text.contains("Fatal error loading the DB"), "\(ended.text)")
      #expect(ended.text.contains("\(command) logs valkey-9"), "\(ended.text)")
    }
  }

  @Test(.enabled(if: has(.apache)))
  func theLogsFilterSearchesTheWholeLogAndTheAnswerHasALimit() async throws {
    try await withModel { model, root in
      model.defaults.set(true, forKey: "agentsAllowed")
      func ask(_ words: String..., isAgent: Bool = true) async -> ControlReply {
        await model.answer(
          ControlRequest(
            arguments: ["logs", "ct-log"] + words, folder: root.path, isAgent: isAgent))
      }
      let project = try folder(
        root, "ct-log", ["index.html": "log", "storage/logs/laravel.log": ""])
      #expect(await model.addSite(Site(name: "ct-log", folder: project), starting: false))
      let shop = try #require(site(model, "ct-log"))
      for log in model.logs(of: shop) { try Data().write(to: log) }
      let empty = await ask()
      #expect(empty.status == 0 && empty.text.hasPrefix("The log is empty: "), "\(empty.text)")
      #expect(await ask("--filter", "x").text == empty.text)
      #expect(await ask(isAgent: false).text == empty.text)

      let laravel = project.appending(path: "storage/logs/laravel.log")
      let many = (1...50_000).map { "line \($0)" }
      let text =
        ["production.ERROR: SQLSTATE[42S02] %d"] + many + [String(repeating: "y", count: 9000)]
      try Data((text.joined(separator: "\n") + "\n").utf8).write(to: laravel)
      for isAgent in [true, false] {
        let found = await ask("--filter", "sqlstate", "--lines", "5", isAgent: isAgent)
        #expect(found.status == 0 && found.text.contains("SQLSTATE[42S02]"), "\(found.text)")
        #expect(found.text.contains(laravel.path) && found.run == nil, "\(found.text)")
        let none = await ask("--filter", "nowhere", isAgent: isAgent)
        #expect(
          none.status == 0 && none.text.hasPrefix("No line holds \"nowhere\" in "), "\(none.text)")
      }
      let last = await ask("--filter", "line ", "--lines", "3")
      #expect(last.text.contains("line 50000") && last.text.contains("line 49998"))
      #expect(!last.text.contains("line 49997") && !last.text.contains("Cut"), "\(last.text)")

      let capped = await ask("--lines", "1000000")
      #expect(capped.text.contains("Cut: "), "\(capped.text.suffix(300))")
      #expect(capped.text.utf8.count < 70_000 && capped.text.contains("line 50000"))
      #expect(!capped.text.contains("line 49000\n"))
      #expect(await ask("--lines", "many").status == 64)
      #expect(await ask("--lines", "0").status == 64)
      let whole = await ask("--lines", "1000000", isAgent: false)
      #expect(whole.run?.dropFirst(5).prefix(3) == ["/usr/bin/tail", "-n", "1000000"])
      let missing = await model.answer(
        ControlRequest(arguments: ["logs", "ct-none"], folder: root.path, isAgent: true))
      #expect(missing.status == 1 && missing.text.hasPrefix("No such site, service or PHP"))
    }
  }

  @Test(.enabled(if: has(.apache)))
  func theCommandTellsErrorsApartAndNamesTheNearestCommand() async throws {
    try await withModel { model, root in
      for (words, status, text) in [
        (["sttaus"], 64, "Did you mean status?"), (["site", "infos", "x"], 64, "site info?"),
        (["site"], 64, "site add <folder> [name]"), (["use", "foo"], 64, "use php <line>"),
        (["help", "lgos"], 64, "Did you mean logs?"), (["zzzzzzzz"], 64, "Try help."),
        (["site", "remove", "ct-none"], 1, "No such site."), (["quit", "now"], 64, "quit"),
        (["logs", "ct-none"], 1, "No such site, service"),
      ] as [([String], Int32, String)] {
        let reply = try await command(words, in: root)
        #expect(reply.status == status && reply.said.isEmpty, "\(words): \(reply)")
        #expect(reply.problem.contains(text), "\(words): \(reply)")
      }
      #expect(try await !command(["zzzzzzzz"], in: root).problem.contains("Did you mean"))
      let help = try await command(["help"], in: root).said.components(separatedBy: "\n")
      #expect(help.first == "Sites" && help.count { $0.isEmpty } == AppModel.groups.count)
      for (title, lines) in AppModel.groups {
        #expect(help.contains(title))
        for row in lines {
          #expect(
            help.count { $0.contains(" \(row.words) ") && $0.hasSuffix(row.meaning) } == 1,
            "\(row.words)")
        }
      }
      for words in [["status"], ["help", "site"], ["site", "new"], ["list"], ["version"]] {
        let reply = try await command(words, in: root)
        #expect(reply.status == 0 && !reply.said.isEmpty && reply.problem.isEmpty, "\(reply)")
      }
      let check = try await command(["check"], in: root)
      #expect(check.status == 1 && check.said.contains("FAIL") && check.problem.isEmpty, "\(check)")
      let nowhere = root.appending(path: "none")
      try FileManager.default.createDirectory(at: nowhere, withIntermediateDirectories: true)
      let closed = try await command(["status"], in: nowhere)
      #expect(closed.status == 69 && closed.said.isEmpty, "\(closed)")
      #expect(closed.problem.contains("is not running"), "\(closed)")
    }
  }

  @Test(.enabled(if: has(.apache, .php)))
  func theCommandTellsWhatTheAppCanDoAndDoesWhatOnlyTheWindowDid() async throws {
    try await withModel { model, root in
      var asked: [String] = []
      var agrees = false
      model.asksPerson = { question, detail, _ in
        asked.append("\(question)|\(detail)")
        return agrees
      }
      model.defaults.set(true, forKey: "agentsAllowed")
      func ask(_ words: String..., isAgent: Bool = false) async -> ControlReply {
        await model.answer(
          ControlRequest(arguments: words, folder: root.path, isAgent: isAgent))
      }
      let project = try folder(
        root, "ct-cmd",
        [
          "public/index.php": "<?php echo 'cmd';", "artisan": "",
          "routes/console.php": "<?php Schedule::command('x')->daily();",
          "composer.json": #"{"require": {"php": "^8.2", "ext-redis": "*", "ext-nothere": "*"}}"#,
          ".env": "APP_URL=https://ct-cmd.test\nQUEUE_CONNECTION=redis\nAPP_DEBUG=true\n",
          ".nvmrc": "v3\n", ".node-version": "lts/argon\n",
        ])
      #expect(await ask("site", "add", project.path).status == 0)
      let line = try #require(site(model, "ct-cmd")?.php)

      let all = await ask("features", isAgent: true)
      #expect(all.status == 0)
      for template in SiteTemplate.allCases { #expect(all.text.contains(template.word)) }
      for service in model.services {
        #expect(all.text.contains("\(service.id)\t\(service.title)"))
        for option in service.kind.options {
          let word = option.id.replacing(/([a-z])([A-Z])/) { "\($0.1)-\($0.2)" }.lowercased()
          #expect(all.text.contains("  \(word)\t"), "\(service.id) \(option.id)")
        }
      }
      for known in model.phpLines {
        #expect(all.text.contains("PHP \(known)\t"))
        #expect(
          all.text.contains("php ini \(known) pcre.jit 1")
            == PHP.linesWithoutPatternJIT.contains(known))
      }
      for name in model.extensions(ofPHP: line) { #expect(all.text.contains(name)) }
      let images = all.text.split(separator: "\n").filter { $0.hasPrefix("  Image formats\t") }
      #expect(images.count == model.phpLines.count, "\(images)")
      #expect(
        images.allSatisfy { $0.contains("GD reads and writes jpeg, png, gif, webp") }, "\(images)")
      if model.extensions(ofPHP: line).contains("imagick") {
        #expect(images.contains { $0.contains("; Imagick reads jpeg") }, "\(images)")
      }
      let known = model.imageFormats
      #expect(known.count == model.phpLines.count)
      model.imageFormats = known.mapValues { _ in ["gd": ["reads": ["kept"], "writes": ["kept"]]] }
      #expect(await ask("features", "php").text.contains("GD reads and writes kept"))
      model.imageFormats = known
      #expect(
        all.text.contains("Not offered\n") && all.text.contains("my.cnf\t") == Self.has(.mysql))
      #expect(await ask("features", "not-offered").text.hasPrefix("Not offered\n"))
      #expect(await ask("features", "nothing").status == 1)

      let missing = await ask("site", "check", "ct-cmd", isAgent: true)
      #expect(missing.text.contains("nothere is asked for by composer.json"))
      #expect(!missing.text.contains("redis is"))
      #expect(missing.text.contains("The queue is redis and no worker runs"))
      #expect(missing.text.contains("No scheduler runs"))
      #expect(missing.text.contains("APP_URL is https://ct-cmd.test"))
      #expect(missing.text.contains(".nvmrc asks for Node.js 3"))
      #expect(missing.text.contains(".node-version asks for lts/argon"))
      #expect(missing.text.contains(#"site_setup {"name": "ct-cmd"}"#))
      #expect(!missing.text.contains("open to others"))
      #expect(!model.troubles.contains { $0.id == "debug ct-cmd" })
      await model.change("ct-cmd") { $0.shared = true }
      #expect(model.troubles.contains { $0.id == "debug ct-cmd" })
      #expect(!model.menuBarImage.hasSuffix("-attention"), "\(model.troubles)")
      #expect(!model.menuBarTitle.contains("attention"))
      let shown = model.selection
      model.selection = .home
      try await AppTests().snapshot(MainView(model: model), named: "home-advice", height: 900)
      model.selection = shown
      #expect(await ask("site", "check", "ct-cmd").text.contains("open to others with APP_DEBUG"))
      await model.change("ct-cmd") { $0.shared = nil }
      #expect(!model.troubles.contains { $0.id == "debug ct-cmd" })

      let notes = project.appending(path: "AGENTS.md")
      try "# Mine\n".write(to: notes, atomically: true, encoding: .utf8)
      #expect(await ask("site", "note", "ct-cmd", isAgent: true).status == 77)
      #expect(await ask("site", "note", "ct-cmd").text == "Written: \(notes.path)")
      let noted = try String(contentsOf: notes, encoding: .utf8)
      #expect(noted.hasPrefix("# Mine\n") && noted.contains("site check ct-cmd`"))
      #expect(noted.contains("https://ct-cmd.local") && noted.contains("PHP \(line)"))
      #expect(model.hasNote(for: try #require(site(model, "ct-cmd"))))
      #expect(await ask("site", "note", "ct-cmd", "remove").status == 0)
      #expect(try String(contentsOf: notes, encoding: .utf8) == "# Mine\n")

      #expect(await ask("php", "ext", "off", "redis", line, isAgent: true).status == 0)
      #expect(!model.phpOptions.uses("redis", in: line))
      #expect(await ask("php", "ext", line).text.contains("redis\toff"))
      #expect(
        await ask("site", "check", "ct-cmd").text.contains("php ext on redis \(line)"))
      model.defaults.set(false, forKey: "agentsMayChange")
      #expect(await ask("php", "ext", "on", "redis", line, isAgent: true).status == 77)
      #expect(await ask("php", "ext", isAgent: true).status == 0)
      model.defaults.set(true, forKey: "agentsMayChange")
      #expect(await ask("php", "ext", "on", "redis", line, isAgent: true).status == 0)
      #expect(model.phpOptions.uses("redis", in: line))
      let newest = try #require(model.phpLines.first)
      #expect(await ask("php", "ext", "off", "opcache").text == "opcache\toff\tPHP \(newest)")
      #expect(await ask("php", "ext", "on", "opcache").status == 0)
      #expect(await ask("php", "ext", "on", "pdo").text.contains("built into PHP"))
      #expect(await ask("php", "ext").text.contains("pdo\tbuilt in"))

      #expect(await ask("php", "ini", line, "memory_limit").text == "memory_limit = 512M")
      let refused = await ask("php", "ini", line, "max_input_vars", "5000", isAgent: true)
      #expect(refused.status == 77 && asked.last?.contains("max_input_vars = 5000") == true)
      agrees = true
      #expect(await ask("php", "ini", line, "max_input_vars", "5000", isAgent: true).status == 0)
      #expect(await ask("php", "ini", line, "max_input_vars", "6000").status == 0)
      #expect(await ask("php", "ini", line, "max_input_vars").text == "max_input_vars = 6000")
      let own = await ask("php", "ini", line).text.split(separator: "\n")
      #expect(own.filter { $0.hasPrefix("max_input_vars") } == ["max_input_vars = 6000"])
      #expect(await ask("php", "ini", line, "memory_limit", "-1").status == 0)
      #expect(await ask("php", "ini", line, "memory_limit").text == "memory_limit = -1")
      #expect(await ask("php", "ini", line, "bad key", "1").status == 64)

      agrees = false
      let worker = ["site", "commands", "ct-cmd", "add", "Queue worker", "sleep", "600"]
      let unwanted = await model.answer(
        ControlRequest(arguments: worker, folder: root.path, isAgent: true))
      #expect(unwanted.status == 77 && asked.last?.contains("sleep 600") == true)
      #expect(site(model, "ct-cmd")?.commands == nil)
      agrees = true
      let added = await model.answer(
        ControlRequest(arguments: worker, folder: root.path, isAgent: true))
      #expect(added.status == 0 && added.text.contains("Queue worker\ton\t"), "\(added.text)")
      #expect(await ask("site", "commands", "ct-cmd", "add", "queue worker", "x").status == 1)
      #expect(await ask("site", "commands", "ct-cmd", "add", "Bad", "a; b").status == 1)
      #expect(await ask("site", "commands", "ct-cmd", "off", "Queue worker").status == 0)
      #expect(site(model, "ct-cmd")?.commands?.first?.isOn == false)
      #expect(await ask("site", "info", "ct-cmd").text.contains("command\tQueue worker\toff"))
      #expect(await ask("site", "commands", "ct-cmd", "remove", "queue-worker").status == 0)
      #expect(site(model, "ct-cmd")?.commands == nil)

      #expect(await ask("site", "port", "ct-cmd").text == "none")
      #expect(await ask("site", "sleeps", "ct-cmd").text == "off")
      #expect(await ask("site", "sleeps", "ct-cmd", "on", isAgent: true).status == 0)
      #expect(await ask("site", "sleeps", "ct-cmd.local").text == "on")
      #expect(await ask("site", "at-open", "ct-cmd", "maybe").status == 64)
      #expect(await ask("site", "remove", "ct-cmd", isAgent: true).status == 77)

      if let valkey = model.services.first(where: { $0.kind == .valkey }),
        let option = valkey.kind.options.first, option.choices.count > 1
      {
        let listed = await ask("set", valkey.id, isAgent: true)
        let setting = try #require(listed.text.split(separator: "\t").first.map(String.init))
        let choices = listed.text.split(separator: "\t")[2].split(separator: " | ")
        #expect(await ask("set", valkey.id, setting, String(choices[1])).status == 0)
        #expect(
          model.choice(of: option, for: try #require(model.services.first { $0.id == valkey.id }))
            == 1)
        #expect(await ask("set", valkey.id, setting, "nothing").status == 1)
        #expect(await ask("set", valkey.id, setting, String(choices[0])).status == 0)
      }
      let filtered = await ask("logs", "ct-cmd", "--lines", "20", "--filter", "fatal error", "-f")
      #expect(
        filtered.run?.prefix(5) == ["/bin/sh", "-c", filtered.run?[2] ?? "", "sh", "fatal error"])
      #expect(filtered.run?.contains("20") == true && filtered.run?.contains("-f") == true)
      #expect(await ask("logs", "php-\(line)").status == 0)
      #expect(await ask("logs", "nothing-here").text.hasPrefix("No such site, service or PHP"))
      #expect(await ask("install").status == 0)
      #expect(await ask("status", "--json").text.contains("\"name\" : \"ct-cmd\""))
      #expect(await ask("status", "--yaml").status == 64)
      #expect(await ask("skill").text == model.skillFolder.path)
    }
  }

  @Test(.enabled(if: has(.apache, .php)))
  func theCommandsTakeRelativeFoldersSubfoldersAndSayWhatIsServed() async throws {
    try await withModel { model, root in
      func ask(_ words: String..., in folder: URL? = nil) async -> ControlReply {
        await model.answer(ControlRequest(arguments: words, folder: (folder ?? root).path))
      }
      let project = try folder(
        root, "ct-rel",
        ["public/index.php": "<?php echo 'rel ', PHP_MAJOR_VERSION, '.', PHP_MINOR_VERSION;"])
      let inside = project.appending(path: "public")
      try Data("SECRET=1".utf8).write(to: inside.appending(path: ".env"))
      let added = await ask("site", "add", ".", in: project)
      #expect(added.status == 0, "\(added.text)")
      #expect(
        site(model, "ct-rel")?.folder.resolvingSymlinksInPath().path
          == project.resolvingSymlinksInPath().path)
      let parent = project.deletingLastPathComponent()
      #expect(await ask("site", "add", "ct-rel", "ct-rel-two.local", in: parent).status == 0)
      #expect(site(model, "ct-rel-two") != nil)
      #expect(await ask("site", "add", project.path, "ct-a.localb").status == 1)
      #expect(await ask("site", "add", project.path, String(repeating: "a", count: 59)).status == 1)
      #expect(model.sites.count == 2)
      #expect(await ask("site", "name", "ct-rel-two", "Second", "one").status == 0)
      #expect(await ask("site", "name", "ct-rel-two.local").text == "Second one")
      #expect(await ask("site", "env", "ct-rel-two", "A=1", "B=x=y").text == "A=1\nB=x=y")
      #expect(await ask("site", "env", "ct-rel-two", "A=").text == "B=x=y")
      #expect(await ask("site", "env", "ct-rel-two", "9=1").status == 64)
      #expect(await ask("site", "env", "ct-rel-two", "B=").text == "No values.")
      #expect(await ask("site", "port", "ct-rel-two", "16999").status == 0)
      #expect(site(model, "ct-rel-two")?.proxy == 16999)
      #expect(await ask("site", "port", "ct-rel-two", "none").status == 0)
      #expect(site(model, "ct-rel-two")?.proxy == nil)
      #expect(await ask("site", "port", "ct-rel-two", "x").status == 64)
      #expect(await ask("remove", "nothing").text.hasPrefix("Not installed. Installed: "))
      #expect(await ask("update", "nothing").text.hasPrefix("Not installed: nothing. "))
      #expect(await ask("remove", "httpd").text.contains("is used by: "))
      let newest = try #require(model.phpLines.first)
      #expect(await settled("rel \(newest)") { try await page(root, "ct-rel") } == "rel \(newest)")
      #expect(await status(root, "ct-rel", "/index.PHP") == "403")
      #expect(await status(root, "ct-rel", "/.env") == "403")
      #expect(await ask("status").text.contains("PHP \(newest)\tRunning"))
      #expect(await ask("start").status == 64)

      if model.phpLines.count > 1, let older = model.phpLines.last {
        #expect(await ask("site", "port", "ct-rel-two", "16999").status == 0)
        let said = await ask("use", "php", older, in: inside)
        #expect(said.status == 0 && said.text.hasSuffix("/ct-rel"), "\(said.text)")
        #expect(site(model, "ct-rel")?.php == older && site(model, "ct-rel-two")?.php == older)
        #expect(await ask("site", "port", "ct-rel-two", "none").status == 0)
        #expect(
          await settled("rel \(older)") { try await page(root, "ct-rel") } == "rel \(older)")
      }
      if model.hasNginx {
        try Data("Require all denied\n".utf8).write(to: inside.appending(path: ".htaccess"))
        let said = await ask("use", "nginx", in: inside)
        #expect(said.status == 0, "\(said.text)")
        #expect(said.text.contains("ct-rel.local: nginx (nginx does not read its .htaccess)"))
        #expect(await status(root, "ct-rel", "/.htaccess") == "403")
        #expect(await ask("stop", "nginx").status == 0)
        #expect(await ask("status").text.contains("\tStopped: nginx"))
        #expect(await ask("use", "apache", "ct-rel.local").text == "ct-rel.local: Apache")
        #expect(await status(root, "ct-rel") == "403")
      }
      let web = try #require(model.webService)
      let twice = [0, 1].map { _ in
        Task { await model.answer(ControlRequest(arguments: ["restart", web.id], folder: "/")) }
      }
      for restart in twice {
        let reply = await restart.value
        #expect(reply.status == 0 && reply.text.contains("Running on port"), "\(reply.text)")
      }
      #expect(await ask("stop", web.id).status == 0)
      #expect(await ask("status").text.contains("\tStopped\n"))

      let app = try folder(root, "ct-port", ["go.mod": ""])
      let suggested = model.suggestion(for: app)
      #expect(suggested.environment == suggested.proxy.map { ["PORT": "\($0)"] })
    }
  }

  @Test(.enabled(if: has(.apache, .php)))
  func aSiteIsNamedByItsNameItsAddressOrAFolder() async throws {
    try await withModel { model, root in
      model.defaults.set(true, forKey: "agentsAllowed")
      func ask(
        _ words: [String], in folder: URL? = nil, isAgent: Bool = false
      ) async -> ControlReply {
        await model.answer(
          ControlRequest(arguments: words, folder: (folder ?? root).path, isAgent: isAgent))
      }
      let shop = try folder(
        root, "ct-shop", ["public/index.php": "<?php", "app/Models/a.php": "", "Other/a.php": ""])
      let other = try folder(root, "ct-second", ["index.php": "<?php"])
      let deep = shop.appending(path: "app/Models")
      #expect(await ask(["site", "add", shop.path]).status == 0)
      #expect(await ask(["site", "add", other.path, "ct-other"]).status == 0)
      await model.change("ct-shop") { $0.extraNames = ["www.ct-shop.local"] }
      let named: [(String, URL)] = [
        ("ct-shop.local", root), ("https://ct-shop.local", root),
        ("https://ct-shop.local:\(Self.https)/cart?x=1", root), ("www.ct-shop.local", root),
        (shop.path, root), (deep.path, root), (".", shop), (".", deep), ("..", deep),
        ("./app", shop), ("projects/ct-shop", root), ("projects/ct-shop/app/", root),
      ]
      for (entry, place) in named {
        for command in [
          ["site", "info"], ["site", "check"], ["site", "commands"], ["site", "uses"],
          ["site", "env"], ["site", "port"], ["site", "sleeps"], ["site", "at-open"],
          ["site", "name"], ["logs", "--lines", "5"], ["start"],
        ] {
          let plain = await ask(command + ["ct-shop"])
          let said = await ask(command + [entry], in: place)
          #expect(
            said.status == plain.status && said.text == plain.text && said.run == plain.run,
            "\(command) \(entry): \(said.text)")
        }
      }
      #expect(
        await ask(["site", "info", "ct-second"], in: other.deletingLastPathComponent()).status == 0)
      let before = model.sites
      for (entry, place) in [
        ("Other", shop), ("app", shop), ("./none", shop), ("/", shop), ("", shop),
      ] {
        let missed = await ask(["site", "remove", entry], in: place)
        #expect(missed.status == 1, "\(entry): \(missed.text)")
        #expect(missed.text == "No such site. Sites: ct-other, ct-shop", "\(missed.text)")
      }
      #expect(model.sites == before)
      #expect(await ask(["site", "sleeps", ".", "on"], in: deep).text == "ct-shop.local")
      #expect(site(model, "ct-shop")?.sleeps == true && site(model, "ct-other")?.sleeps == nil)
      #expect(await ask(["use", "apache", other.path]).text == "ct-other.local: Apache")

      let version = root.appending(path: ".php-version")
      let older = try #require(model.phpLines.last)
      let nowhere = await ask(["use", "php", older], isAgent: true)
      #expect(nowhere.status == 1, "\(nowhere.text)")
      #expect(
        nowhere.text.contains(#"use_php {"line": "\#(older)", "site": "<site>"}"#),
        "\(nowhere.text)")
      let typed = await ask(["use", "php", older]).text
      #expect(typed.contains("use php \(older) --site <site>"), "\(typed)")
      #expect(nowhere.text.contains("ct-other, ct-shop"), "\(nowhere.text)")
      #expect(!FileManager.default.fileExists(atPath: version.path))
      let newest = try #require(site(model, "ct-other")?.php)
      for entry in ["ct-shop", "https://ct-shop.local/", deep.path] {
        await model.change("ct-shop") { $0.php = newest }
        let used = await ask(["use", "php", older, "--site", entry], isAgent: true)
        #expect(used.status == 0, "\(used.text)")
        #expect(used.text.hasPrefix("PHP \(older) for ct-shop.local in /"), "\(used.text)")
        #expect(site(model, "ct-shop")?.php == older && site(model, "ct-other")?.php == newest)
      }
      #expect(
        try String(contentsOf: shop.appending(path: ".php-version"), encoding: .utf8)
          == "\(older)\n")
      #expect(!FileManager.default.fileExists(atPath: version.path))
      #expect(await ask(["use", "php", older, "--site", "ct-none"]).status == 1)
      #expect(await ask(["use", "php", older, "--site"]).status == 64)

      #expect(await ask(["site", "add", shop.path, "ct-twin"]).status == 0)
      let both = await ask(["site", "info", "."], in: shop)
      #expect(
        both.status == 1 && both.text.hasSuffix("Say which: ct-shop, ct-twin"), "\(both.text)")
      #expect(await ask(["site", "info", "ct-twin"], in: shop).status == 0)
      let all = await ask(["use", "php", newest, "--site", "."], in: shop)
      #expect(all.text.contains("ct-shop.local, ct-twin.local"), "\(all.text)")
    }
  }

  @Test(.enabled(if: has(.apache, .php, .mysql, .node)))
  func siteCheckNamesWhatStopsAClonedProjectInTheOrderToMendIt() async throws {
    try await withModel { model, root in
      func check(_ name: String) async -> [(kind: String, problem: String, command: String?)] {
        let request = ControlRequest(
          arguments: ["site", "check", name, "--json"], folder: root.path)
        let reply = await model.answer(request)
        let object =
          try? JSONSerialization.jsonObject(with: Data(reply.text.utf8)) as? [String: Any]
        return ((object?["findings"] as? [[String: Any]]) ?? []).map {
          ($0["kind"] as? String ?? "", $0["problem"] as? String ?? "", $0["command"] as? String)
        }
      }
      func add(_ folder: URL) async { #expect(await model.addSite(model.suggestion(for: folder))) }
      let name = appName.lowercased()
      let other = try #require(model.phpLines.last)
      let clone = try folder(
        root, "ct-clone",
        [
          "public/index.php": "<?php echo 'clone';", "artisan": "\n", ".git/HEAD": "",
          "composer.json": """
          {"type": "project",
           "require": {"php": "~\(other).0", "ext-zend-opcache": "*", "laravel/framework": "^13"}}
          """,
          ".env.example": "APP_KEY=\n", "package.json": "{}", "pnpm-lock.yaml": "",
        ])
      await add(clone)
      let cloned = await check("ct-clone")
      #expect(
        cloned.map(\.kind) == [
          "phpVersion", "artisan", "env", "packages", "packages",
        ],
        "\(cloned)")
      #expect(cloned.first?.command == "\(name) use php \(other) --site ct-clone")
      #expect(
        cloned.dropFirst().first?.command == "git -C \"\(clone.path)\" checkout -- artisan")
      for step in cloned.dropFirst(2).prefix(3) {
        #expect(step.command == "\(name) site setup ct-clone")
      }
      #expect(cloned.contains { $0.problem.contains("pnpm-lock.yaml") }, "\(cloned)")
      try FileManager.default.copyItem(
        at: clone.appending(path: ".env.example"), to: clone.appending(path: ".env"))
      try FileManager.default.removeItem(at: clone.appending(path: "artisan"))
      await model.change("ct-clone") { $0.php = other }
      let later = await check("ct-clone")
      #expect(later.map(\.kind) == ["artisan", "packages", "packages"], "\(later)")
      #expect(later.first?.problem.contains("no artisan") == true)
      try "<?php".write(
        to: clone.appending(path: "artisan"), atomically: true, encoding: .utf8)
      #expect(await check("ct-clone").map(\.kind).contains("key"))
      try "APP_KEY=base64:x\n".write(
        to: clone.appending(path: ".env"), atomically: true, encoding: .utf8)
      #expect(await !check("ct-clone").map(\.kind).contains("key"))

      let mysql = try #require(model.services.first { $0.id == "mysql-8.4" })
      await add(
        try folder(
          root, "ct-lost",
          [
            "index.php": "<?php",
            ".env": "DB_CONNECTION=mysql\nDB_PORT=\(mysql.port)\nDB_DATABASE=ct_lost\n",
          ]))
      #expect(await running(mysql))
      #expect(await check("ct-lost").map(\.command) == ["\(name) db create ct_lost mysql-8.4"])
      await mysql.createDatabase("ct_lost")
      #expect(await check("ct-lost").isEmpty)
      await mysql.stop()
      #expect(await check("ct-lost").map(\.kind) == ["service"])
      await model.change("ct-lost") { $0.uses = ["valkey-0.1"] }
      let ofServices = await model.answer(
        ControlRequest(arguments: ["site", "check", "ct-lost", "--json"], folder: root.path))
      let object = try #require(
        JSONSerialization.jsonObject(with: Data(ofServices.text.utf8)) as? [String: Any])
      let services = (object["findings"] as? [[String: Any]])?.filter {
        $0["kind"] as? String == "service"
      }
      #expect(services?.map { $0["service"] as? String } == ["mysql-8.4", "valkey-0.1"])
      let told = services?.compactMap { $0["problem"] as? String } ?? []
      #expect(told.first?.hasPrefix("MySQL 8.4 is stopped (") == true, "\(told)")
      #expect(told.last?.hasPrefix("Valkey 0.1 is not installed (") == true, "\(told)")

      if let line = model.phpLines.first(where: { model.extensions(ofPHP: $0).contains("swoole") })
      {
        await add(
          try folder(
            root, "ct-octane",
            [
              "public/index.php": "<?php", "artisan": "<?php sleep(600);",
              "vendor/autoload.php": "",
              "composer.json": #"{"require": {"laravel/octane": "^2.28"}}"#,
            ]))
        await model.change("ct-octane") { $0.php = line }
        let steps = await check("ct-octane").filter { $0.kind == "octane" }
        let port = model.nextAppPort()
        let serve = "php artisan octane:start --server=swoole --host=127.0.0.1 --port=\(port)"
        #expect(
          steps.map(\.command) == [
            "\(name) php ext on swoole \(line)", "php artisan octane:install --server=swoole",
            "\(name) site port ct-octane \(port)",
            "\(name) site commands ct-octane add Server \"\(serve)\"",
          ], "\(steps)")
        #expect(steps.first?.problem.contains("step 1 of 4") == true)
        await model.change("ct-octane") { $0.proxy = port }
        #expect(await check("ct-octane").filter { $0.kind == "octane" }.count == 3)
        await model.change("ct-octane") {
          $0.commands = [SiteCommand(name: "Server", command: serve, runs: true)]
        }
        #expect(await !check("ct-octane").contains { $0.kind == "octane" })
      }

      let python = try folder(
        root, "ct-python", ["manage.py": "", "requirements.txt": "django\n"])
      await add(python)
      let lacking = await check("ct-python").filter { $0.kind == "packages" }
      #expect(lacking.count == 1 && lacking[0].problem.contains(".venv"), "\(lacking)")
      try FileManager.default.createDirectory(
        at: python.appending(path: ".venv"), withIntermediateDirectories: true)
      #expect(await !check("ct-python").contains { $0.kind == "packages" })

      let whole = try folder(root, "ct-whole", ["index.html": "whole"])
      await add(whole)
      let request = ControlRequest(arguments: ["site", "check", "ct-whole"], folder: root.path)
      #expect(await model.answer(request).text == "Nothing is missing.")
    }
  }

  nonisolated static func misfits(
    _ value: Any, _ shape: [String: Any], at place: String
  ) -> [String] {
    switch shape["type"] as? String {
    case "string": return value is String ? [] : ["\(place) is no text: \(value)"]
    case "number":
      return value is NSNumber ? [] : ["\(place) is no number: \(value)"]
    case "integer", "boolean":
      let isTruth = (value as? NSNumber).map { CFGetTypeID($0) == CFBooleanGetTypeID() }
      return isTruth == (shape["type"] as? String == "boolean") ? [] : ["\(place): \(value)"]
    case "array":
      guard let list = value as? [Any], let item = shape["items"] as? [String: Any] else {
        return ["\(place) is no list"]
      }
      return list.enumerated().flatMap { misfits($1, item, at: "\(place)[\($0)]") }
    default:
      guard let row = value as? [String: Any] else { return ["\(place) is no object"] }
      if let every = shape["additionalProperties"] as? [String: Any] {
        return row.flatMap { misfits($1, every, at: "\(place).\($0)") }
      }
      let known = shape["properties"] as? [String: [String: Any]] ?? [:]
      let missing = (shape["required"] as? [String] ?? []).filter { row[$0] == nil }
      return missing.map { "\(place) lacks \($0)" }
        + row.flatMap { key, value in
          known[key].map { misfits(value, $0, at: "\(place).\(key)") }
            ?? ["\(place) has \(key), which its schema does not name"]
        }
    }
  }

  @Test(.enabled(if: has(.apache, .php, .valkey, .mysql)))
  func theAnswersAsJSONFitTheSchemasOfTheirToolsAndHoldWhatTheTextsSay() async throws {
    try await withModel { model, root in
      model.defaults.set(true, forKey: "agentsAllowed")
      func answer(_ words: [String], isAgent: Bool = false) async -> ControlReply {
        await model.answer(ControlRequest(arguments: words, folder: root.path, isAgent: isAgent))
      }
      func object(_ words: String...) async throws -> [String: Any] {
        let reply = await answer(words + ["--json"])
        #expect(reply.status == 0 && reply.json == nil && reply.run == nil, "\(reply.text)")
        return try #require(
          try JSONSerialization.jsonObject(with: Data(reply.text.utf8)) as? [String: Any])
      }
      let project = try folder(
        root, "ct-json",
        [
          "artisan": "", "public/index.php": "<?php echo 'json';",
          "composer.json": #"{"require": {"ext-nothere": "*"}}"#,
          ".env": "QUEUE_CONNECTION=redis\nREDIS_PORT=16943\n",
        ])
      #expect(await answer(["site", "add", project.path]).text.contains("ct-json.local"))
      #expect(
        await answer(["site", "commands", "ct-json", "add", "Long one", "sleep", "600"]).status
          == 0)

      let listed = try #require(
        MCP.answer(
          to: Data(#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#.utf8), name: "a",
          version: "1"
        ) { _ in ControlReply(text: "") })
      let result = try JSONSerialization.jsonObject(with: listed) as? [String: Any]
      let tools = try #require((result?["result"] as? [String: Any])?["tools"] as? [[String: Any]])
      let shapes = Dictionary(
        uniqueKeysWithValues: tools.compactMap { tool in
          (tool["outputSchema"] as? [String: Any]).map { (tool["name"] as? String ?? "", $0) }
        })
      for (tool, words) in [
        ("status", ["status"]), ("site_info", ["site", "info", "ct-json"]),
        ("site_check", ["site", "check", "ct-json"]), ("features", ["features"]),
        ("features", ["features", "php"]), ("features", ["features", "valkey-9"]),
        ("features", ["features", "not-offered"]), ("logs", ["logs", "ct-json"]),
        ("logs", ["logs", "ct-json", "--filter", "no such words"]),
        ("connections", ["connections", "ct-json"]), ("connections", ["connections", "mysql"]),
        ("site_queries", ["site", "queries", "ct-json"]), ("php_limits", ["php", "limits"]),
        ("databases", ["db", "list"]), ("database_backups", ["db", "backups"]),
        ("updates", ["updates"]),
      ] {
        let reply = await answer(words, isAgent: true)
        #expect(reply.status == 0 && reply.text.first != "{", "\(words): \(reply.text)")
        let json = try #require(reply.json, "\(words)")
        let value = try JSONSerialization.jsonObject(with: Data(json.utf8))
        let shape = try #require(shapes[tool])
        #expect(Self.misfits(value, shape, at: tool) == [], "\(words)")
      }

      let status = try await object("status")
      let rows = try #require(status["sites"] as? [[String: Any]])
      let mine = try #require(rows.first { $0["name"] as? String == "ct-json" })
      #expect(mine["webServer"] as? String == "apache" && mine["port"] == nil)
      #expect((mine["uses"] as? [[String: Any]])?.first?["id"] as? String == "valkey-9")
      let command = try #require((mine["commands"] as? [[String: Any]])?.first)
      #expect(command["name"] as? String == "Long one" && command["on"] as? Bool == true)
      #expect(command["command"] as? String == "sleep 600")
      #expect((status["php"] as? [Any])?.count == model.phpLines.count)
      #expect((status["work"] as? [Any])?.isEmpty == true)
      let info = try await object("site", "info", "ct-json.local")
      #expect(Set(info.keys) == Set(mine.keys) && info["folder"] as? String == project.path)

      let check = try await object("site", "check", "ct-json")
      let findings = try #require(check["findings"] as? [[String: Any]])
      let worker = try #require(findings.first { $0["kind"] as? String == "queue" })
      #expect(worker["tool"] as? String == "site_commands")
      let given = try #require(worker["arguments"] as? [String: String])
      let words = try #require(MCP.tools.first { $0.name == "site_commands" }).words(given)
      #expect(
        words == [
          "site", "commands", "ct-json", "add", "Queue worker", "php artisan queue:work",
        ])
      let said = await answer(["site", "check", "ct-json"]).text
      #expect(said.contains("high,default): \(worker["command"] as? String ?? "-")\n"), "\(said)")

      let logs = try await object("logs", "httpd", "--lines", "2")
      let file = try #require((logs["files"] as? [[String: Any]])?.first)
      #expect((file["lines"] as? [String])?.count == 2, "\(logs)")
      #expect(await answer(["logs", "httpd", "-f", "--json"]).status == 64)
      let env = try await object("connections", "mysql-8.4", "shop")
      let server = try #require((env["connections"] as? [[String: Any]])?.first)
      #expect((server["env"] as? [String: String])?["DB_DATABASE"] == "shop")
      #expect(server["port"] as? Int == Self.ports["mysqlPort"])
      let ofSite = try await object("connections", "ct-json")
      #expect((ofSite["unlinkedDatabase"] as? [String: Any])?["name"] as? String == "ct_json")
      let features = try await object("features", "valkey")
      #expect(Set(features.keys) == ["services"])

      let wrong = await answer(["site", "info", "nothing", "--json"])
      #expect(wrong.status == 1 && wrong.text.hasPrefix("No such site"))
      #expect(await answer(["start", "ct-json", "--json"]).status == 64)
      let echoed = await answer(["site", "commands", "ct-json", "add", "E", "sleep 600", "--json"])
      #expect(echoed.text.contains("sleep 600 --json"), "\(echoed.text)")
      let all = try await self.command(["list", "--json"], in: root)
      let parts = try #require(
        try JSONSerialization.jsonObject(with: Data(all.said.utf8)) as? [String: [[String: Any]]])
      #expect(Set(parts.keys) == ["sites", "services", "php", "languages", "offered"])
      #expect(parts["sites"]?.first?["name"] as? String == "ct-json")
      #expect(parts["services"]?.contains { $0["id"] as? String == "valkey-9" } == true)
    }
  }

  @Test(.enabled(if: has(.apache, .mysql, .valkey, .mailpit)))
  func theConnectionValuesArePrintedAndWrittenIntoTheEnvFile() async throws {
    try await withModel { model, root in
      model.defaults.set(true, forKey: "agentsAllowed")
      var asked: [String] = []
      var agrees = false
      model.asksPerson = { question, detail, _ in
        asked.append("\(question)|\(detail)")
        return agrees
      }
      func ask(_ words: String..., isAgent: Bool = true) async -> ControlReply {
        await model.answer(ControlRequest(arguments: words, folder: root.path, isAgent: isAgent))
      }
      let mysql = try #require(model.services.first { $0.id == "mysql-8.4" })
      let said = await ask("connections", mysql.id, "ct_shop")
      #expect(said.status == 0, "\(said.text)")
      let rows = said.text.components(separatedBy: "\n")
      for row in [
        "service\t\(mysql.id)\t\(mysql.title)\tStopped", "host\t127.0.0.1", "port\t\(mysql.port)",
        "user\troot", "password\tnone, leave it empty", "database\tct_shop",
        "DATABASE_URL=mysql://root@127.0.0.1:\(mysql.port)/ct_shop",
      ] + Connections.database(.mysql, port: mysql.port, name: "ct_shop") {
        #expect(rows.contains(row), "\(row) in \(said.text)")
      }
      let nameless = await ask("connections", mysql.id)
      let given = #"connections {"database": "<database>", "name": "\#(mysql.id)"}"#
      #expect(nameless.text.contains(given), "\(nameless.text)")
      let typed = await ask("connections", mysql.id, isAgent: false).text
      #expect(typed.contains("connections \(mysql.id) <database>"), "\(typed)")
      let valkey = await ask("connections", "valkey")
      #expect(valkey.text.contains("REDIS_PORT=16943") && valkey.text.contains("user\tnone"))
      #expect(await ask("connections", "mailpit").text.contains("MAIL_PORT=16952"))
      if model.services.contains(where: { $0.kind == .typesense }) {
        #expect(await ask("connections", "typesense").text.contains("TYPESENSE_API_KEY=xyz"))
      }
      let web = await ask("connections", "httpd")
      #expect(web.status == 1 && web.text.contains("valkey-9"), "\(web.text)")
      #expect(await ask("connections", "ct-none").status == 1)
      #expect(await ask("connections", mysql.id, "a b").status == 64)
      let json = await ask("status", "--json", isAgent: false).text
      #expect(json.contains(#""user" : "root""#) && json.contains(#""host" : "127.0.0.1""#))
      #expect(json.contains("connections \(mysql.id)"), "\(json)")

      let bare = try folder(root, "ct-bare", ["index.php": "<?php"])
      let project = try folder(
        root, "ct-env",
        [
          "artisan": "", "public/index.php": "<?php",
          ".env": "APP_KEY=abc\nMAIL_HOST=smtp.example\n",
        ])
      for one in [bare, project] {
        #expect(await ask("site", "add", one.path, isAgent: false).status == 0)
      }
      let file = project.appending(path: ".env")
      let read = { try String(contentsOf: file, encoding: .utf8) }
      let first = try read()
      let info = await ask("site", "info", "ct-env", isAgent: false).text
      #expect(info.contains("connections\t\(appName.lowercased()) connections ct-env"), "\(info)")
      let ofSite = await ask("connections", "ct-env")
      let site = try #require(site(model, "ct-env"))
      for line in model.connectionLines(for: site) + model.storeGroups(for: site).flatMap(\.lines) {
        #expect(ofSite.text.contains("\n\(line)"), "\(line) in \(ofSite.text)")
      }
      #expect(ofSite.text.contains(#"database_create {"name": "ct_env""#), "\(ofSite.text)")

      let refused = await ask("site", "write-env", "ct-env")
      #expect(refused.status == 77 && asked.count == 1)
      #expect(asked.last?.contains("MAIL_HOST=127.0.0.1") == true, "\(asked)")
      #expect(asked.last?.contains(file.path) == true, "\(asked)")
      #expect(try read() == first)
      model.defaults.set(false, forKey: "agentsMayChange")
      #expect(await ask("site", "write-env", "ct-env").text.contains("switched off for agents"))
      #expect(await ask("connections", "ct-env").status == 0 && asked.count == 1)
      model.defaults.set(true, forKey: "agentsMayChange")
      agrees = true
      let written = await ask("site", "write-env", "ct-env", mysql.id, "ct_shop")
      #expect(written.status == 0, "\(written.text)")
      #expect(written.text.contains("DB_DATABASE") && !written.text.contains("ct_shop"))
      let now = try read()
      #expect(now.hasPrefix("APP_KEY=abc\nMAIL_HOST=smtp.example\n"), "\(now)")
      #expect(now.contains("DB_PORT=\(mysql.port)\nDB_DATABASE=ct_shop\n"), "\(now)")
      #expect(
        try String(contentsOf: project.appending(path: model.envCopyName), encoding: .utf8) == first
      )
      #expect(model.uses(of: site).contains { $0.id == mysql.id })
      #expect(!written.text.contains("restart ct-env"), "\(written.text)")
      let again = await ask("site", "write-env", "ct-env", mysql.id)
      #expect(again.status == 0 && again.text.hasPrefix("Nothing to change"), "\(again.text)")
      #expect(asked.count == 2)
      await model.change("ct-env") {
        $0.commands = [SiteCommand(name: "Worker", command: "/bin/sleep 600", runs: true)]
      }
      let whole = await ask("site", "write-env", "ct-env", isAgent: false)
      #expect(
        whole.status == 0 && whole.text.hasSuffix(": \(appName.lowercased()) restart ct-env"),
        "\(whole.text)")
      #expect(try read().contains("MAIL_HOST=127.0.0.1\n") && asked.count == 2)
      #expect(whole.text.contains("Changed: MAIL_HOST"), "\(whole.text)")
      #expect(!written.text.contains("Changed:"), "\(written.text)")
      #expect(whole.text.contains("as it was: \(model.envCopyName)-2"), "\(whole.text)")
      for (name, text) in [(model.envCopyName, first), ("\(model.envCopyName)-2", now)] {
        #expect(
          try String(contentsOf: project.appending(path: name), encoding: .utf8) == text, "\(name)")
      }
      #expect(await ask("connections", "ct-env").text.contains("DB_DATABASE=ct_shop"))
      #expect(await ask("site", "write-env", "ct-env", "httpd").status == 1)
      #expect(await ask("site", "write-env", "ct-env", mysql.id, "a\nB=1").status == 64)
      let none = await ask("site", "write-env", "ct-bare")
      #expect(none.status == 1 && none.text.contains(".env"), "\(none.text)")
      #expect(!FileManager.default.fileExists(atPath: bare.appending(path: ".env").path))
    }
  }

  @Test(.enabled(if: has(.apache, .php, .valkey)))
  func aCommandThatDidNothingOrStartedNothingSaysSo() async throws {
    try await withModel(own: ["valkey": 1]) { model, root in
      let reply = await model.answer(
        ControlRequest(arguments: ["site", "env", "ct-none", "A=1"], folder: root.path))
      #expect(reply.status == 1, "\(reply.text)")
      #expect(reply.text.hasSuffix("First: \(appName.lowercased()) install httpd"), "\(reply.text)")
    }
    try await withModel { model, root in
      model.defaults.set(true, forKey: "agentsAllowed")
      var asked: [String] = []
      var agrees = false
      model.asksPerson = { _, detail, _ in
        asked.append(detail)
        return agrees
      }
      func ask(_ words: String..., isAgent: Bool = false) async -> ControlReply {
        await model.answer(ControlRequest(arguments: words, folder: root.path, isAgent: isAgent))
      }
      let setup = SiteSetup(
        of: {
          var site = Site(name: "ct-worker", folder: root)
          site.commands = [
            SiteCommand(name: "Worker", command: "/bin/ls /nowhere-at-all", runs: true)
          ]
          return site
        }())
      let failing = try folder(
        root, "ct-worker",
        [
          "index.html": "worker",
          AppModel.setupFile: String(decoding: try JSONEncoder().encode(setup), as: UTF8.self),
        ])
      let added = await ask("site", "add", failing.path)
      #expect(added.status == 1, "\(added.text)")
      #expect(added.text.hasPrefix("https://ct-worker.local:\(Self.https)\n"), "\(added.text)")
      #expect(added.text.contains("The site is added"), "\(added.text)")
      #expect(added.text.contains("Worker stopped unexpectedly"), "\(added.text)")
      #expect(added.text.contains("nowhere-at-all: No such file or directory"), "\(added.text)")
      #expect(site(model, "ct-worker") != nil)

      let holder = try Waker { _ in false }
      defer { holder.stop() }
      model.defaults.set(Int(holder.port), forKey: "valkeyPort")
      #expect(await ask("set", "valkey-9", "memory", "256-mb").status == 0)
      let cached = try folder(
        root, "ct-cached", ["index.php": "<?php", ".env": "REDIS_PORT=\(holder.port)\n"])
      let half = await ask("site", "add", cached.path)
      #expect(half.status == 1 && half.text.contains("Valkey 9: "), "\(half.text)")
      #expect(half.text.contains("Port \(holder.port) is held by"), "\(half.text)")
      let plain = try folder(root, "ct-plain", ["index.php": "<?php"])
      let fine = await ask("site", "add", plain.path)
      #expect(
        fine.status == 0 && fine.text == "https://ct-plain.local:\(Self.https)", "\(fine.text)")

      let bad = await ask("site", "commands", "ct-plain", "add", "Bad", "a; b", isAgent: true)
      #expect(bad.status == 1 && bad.text.contains("one program with its arguments"), "\(bad.text)")
      #expect(asked.isEmpty, "\(asked)")
      await model.change("ct-plain") {
        $0.commands = [SiteCommand(name: "Held", command: "/bin/sleep 600")]
      }
      let held = await ask("site", "commands", "ct-plain", "on", "Held", isAgent: true)
      #expect(held.status == 77 && asked.last?.contains("/bin/sleep 600") == true, "\(asked)")
      #expect(site(model, "ct-plain")?.commands?.first?.isOn == false)
      agrees = true
      #expect(await ask("site", "commands", "ct-plain", "on", "Held", isAgent: true).status == 0)
      #expect(site(model, "ct-plain")?.commands?.first?.isOn == true && asked.count == 2)
      #expect(await ask("site", "commands", "ct-plain", "off", "Held", isAgent: true).status == 0)
      #expect(await ask("site", "commands", "ct-plain", "on", "Held").status == 0)
      #expect(asked.count == 2)

      let line = await ask("php", "ext", "off", "redis", "7.0")
      #expect(line.status == 1, "\(line.text)")
      #expect(
        line.text
          == "PHP 7.0 is not installed. Here: \(model.phpLines.joined(separator: ", "))",
        "\(line.text)")

      let web = try #require(model.webService)
      _ = await model.setPort(Int(holder.port), of: web)
      let opened = await ask("open", "ct-plain")
      #expect(opened.status == 1, "\(opened.text)")
      #expect(opened.text.contains("Port \(holder.port) is held by"), "\(opened.text)")
      let projects = root.appending(path: "projects")
      model.defaults.set(projects.path, forKey: "projectsFolder")
      let made = await ask("site", "new", "static", "ct-made")
      #expect(made.status == 1, "\(made.text)")
      let place = projects.appending(path: "ct-made").path
      #expect(made.text.hasPrefix("https://ct-made.local:\(Self.https)\n\(place)\n"))
      #expect(made.text.contains("The project is made, but its site does not run"), "\(made.text)")
      #expect(made.text.contains("Port \(holder.port) is held by"), "\(made.text)")
    }
  }

  nonisolated static let settingsWorker = #"""
    <?php
    $line = PHP_MAJOR_VERSION . '.' . PHP_MINOR_VERSION . ' ' . ini_get('memory_limit') . ' '
      . (extension_loaded('redis') ? 'redis' : 'bare');
    file_put_contents(__DIR__ . '/started.txt', "$line\n", FILE_APPEND);
    sleep(900);
    """#

  @Test(.enabled(if: has(.apache, .php)))
  func aSitesCommandsStartAgainWhenTheSettingsOfTheirPHPChange() async throws {
    try await withModel { model, root in
      func ask(_ words: String...) async -> ControlReply {
        await model.answer(ControlRequest(arguments: words, folder: root.path))
      }
      let (line, older) = (
        try #require(PHP.toolLine(in: Self.installed)), try #require(model.phpLines.last)
      )
      try #require(line != older)
      for (name, php) in [("ct-queue", line), ("ct-still", older)] {
        let made = try folder(
          root, name, ["index.php": "<?php", "worker.php": Self.settingsWorker])
        var site = Site(name: name, folder: made, php: php)
        site.commands = [
          SiteCommand(name: "Worker", command: "php worker.php", runs: true),
          SiteCommand(name: "Assets", command: "/bin/sleep 900", runs: true),
        ]
        #expect(await model.addSite(site))
      }
      @MainActor func seen(_ name: String) -> [String] {
        (try? lines(of: root.appending(path: "projects/\(name)/started.txt"))) ?? []
      }
      func last(_ wanted: String, of name: String = "ct-queue") async -> String {
        await settled(wanted) { seen(name).last ?? "" }
      }
      #expect(await last("\(line) 512M redis") == "\(line) 512M redis")
      #expect(await last("\(older) 512M redis", of: "ct-still") == "\(older) 512M redis")
      #expect(await ask("php", "ini", line, "memory_limit", "300M").status == 0)
      #expect(await last("\(line) 300M redis") == "\(line) 300M redis")
      #expect(await ask("php", "ext", "off", "redis", line).status == 0)
      #expect(await last("\(line) 300M bare") == "\(line) 300M bare")
      let count = seen("ct-queue").count
      let shop = try #require(site(model, "ct-queue"))
      model.setRecords(shop, true)
      try await model.web?.apply()
      #expect(await ask("site", "name", "ct-queue", "Queue").status == 0)
      model.setRecords(shop, false)
      try await model.web?.apply()
      #expect(seen("ct-queue").count == count, "\(seen("ct-queue"))")
      #expect(await ask("use", "php", older, "--site", "ct-queue").status == 0)
      #expect(await last("\(older) 512M redis") == "\(older) 512M redis")
      #expect(seen("ct-still").count == 1, "\(seen("ct-still"))")
      #expect(model.status(of: shop).text == "Running")
    }
  }

  @Test(.enabled(if: has(.apache)))
  func aStaticSiteAnAppSiteAndTheSuggestionsForAFolder() async throws {
    try await withModel { model, root in
      let plain = try folder(
        root, "ct-static", ["index.html": "static page", "run.php": "<?php echo 'ran';"])
      let suggested = model.suggestion(for: plain)
      #expect(suggested.name == "ct-static" && suggested.php == nil && suggested.proxy == nil)
      #expect(await model.addSite(suggested))
      #expect(await settled("static page") { try await page(root, "ct-static") } == "static page")
      #expect(await status(root, "ct-static", "/run.php") == "403")
      let listed = CommandLineTool.list(in: Locations(root: root), defaults: .standard)
        .map(\.line)
      #expect(listed.first { $0.hasPrefix("service\tApache") }?.contains("\trunning\t2.") == true)
      #expect(listed.contains { $0.hasPrefix("language\t") })
      let guide = try await page(root, AppModel.startName)
      #expect(guide.contains("<title>\(appName) Guide</title>"))
      let outside = ["src=\"http", "href=\"//", "fetch(", "XMLHttpRequest", "import("]
      #expect(!outside.contains(where: guide.contains))
      #expect(guide.contains("<symbol id=\"m-php\"") && guide.contains(".t-php{background-color:#"))
      #expect(guide.contains("\"\(model.ownCommand.path)\" mcp"))
      #expect(guide.contains("href=\"https://mailpit.local:\(Self.https)\""))
      #expect(guide.contains("<code>\(AppModel.startName) help</code>"))
      let unfilled = [
        "{name}", "{command}", "{port}", "{version}", "{marks}", "{bin}", "{source}", "{support}",
        "{lang}", "{dir}", "{languages}",
      ]
      #expect(Legal.support.isEmpty && !guide.contains("Donate"))
      #expect(!unfilled.contains(where: guide.contains))
      #expect(await status(root, AppModel.startName, "/icon.png") == "200")
      #expect(await !model.addSite(Site(name: AppModel.startName, folder: plain)))
      let plainHTTP = [
        "--output", "/dev/null", "--write-out", "%{http_code} %{redirect_url}", "--resolve",
        "ct-static.local:\(Self.http):127.0.0.1", "http://ct-static.local:\(Self.http)/a?b=1",
      ]
      #expect(try await curl(plainHTTP) == "307 https://ct-static.local:\(Self.https)/a?b=1")
      if model.hasNginx {
        await model.change("ct-static") { $0.server = "nginx" }
        #expect(model.siteFailure == nil)
        let direct = ["--header", "Host: ct-static.local", "http://127.0.0.1:\(Self.nginx)/"]
        #expect(await settled("static page") { try await curl(direct) } == "static page")
        #expect(try await page(root, "ct-static") == "static page")
        #expect(await status(root, "ct-static", "/run.php") == "403")
      }

      let node = try folder(
        root, "ct-node",
        [
          "package.json": "{}",
          "server.js": """
          require('http').createServer((q, s) => s.end(['node', q.headers['x-forwarded-proto'],
            q.headers.host, process.env.CT_VALUE].join(' '))).listen(process.env.PORT, '127.0.0.1')
          """,
        ])
      let asApp = model.suggestion(for: node)
      #expect(asApp.proxy.map { $0 >= 4100 } == true)
      #expect(
        asApp.commands == [
          SiteCommand(name: "Server", command: "npm run dev -- --port $PORT", runs: true)
        ])
      if Self.has(.node) {
        var site = Site(name: "ct-node", folder: node, proxy: 16990)
        site.commands = [SiteCommand(name: "Server", command: "node server.js", runs: true)]
        site.environment = ["PORT": "16990", "CT_VALUE": "seen"]
        #expect(await model.addSite(site))
        #expect(model.siteFailure == nil)
        let wanted = "node https ct-node.local:\(Self.https) seen"
        #expect(await settled(wanted) { try await page(root, "ct-node") } == wanted)
        let saved = try #require(self.site(model, "ct-node"))
        let command = try #require(saved.commands?.first)
        #expect(model.status(of: command, in: saved) == "Running")
        await model.change("ct-node") { $0.commands?[0].runs = false }
        #expect(await settled("503") { await status(root, "ct-node") } == "503")
        #expect(!somethingListens(on: 16990))
        await model.change("ct-node") { $0.commands?[0].runs = true }
        #expect(await settled(wanted) { try await page(root, "ct-node") } == wanted)
        let web = try #require(model.webService)
        await web.toggle()
        #expect(!web.isRunning && !somethingListens(on: 16990))
        await web.toggle()
        #expect(await settled(wanted) { try await page(root, "ct-node") } == wanted)
      }
      if let line = model.phpLines.last {
        let app = try folder(
          root, "ct-builtin",
          ["index.php": "<?php echo 'builtin ', PHP_MAJOR_VERSION, '.', PHP_MINOR_VERSION;"])
        var site = Site(name: "ct-builtin", folder: app, proxy: 16991)
        site.commands = [
          SiteCommand(name: "Server", command: "php\(line) -S 127.0.0.1:$PORT", runs: true)
        ]
        site.environment = ["PORT": "16991"]
        #expect(await model.addSite(site))
        #expect(
          await settled("builtin \(line)") { try await page(root, "ct-builtin") }
            == "builtin \(line)")
      }

      let older = { (kind: ServiceKind) in
        kind.installed(in: Self.installed).last.map(kind.line(of:)) ?? ""
      }
      let languages: [(ServiceKind, Int, String, [String: String])] = [
        (
          .python, 16993, "python3 server.py",
          [
            ".python-version": older(.python),
            "server.py": """
            import http.server, os, sys
            class Page(http.server.BaseHTTPRequestHandler):
                def do_GET(self):
                    text = "python %d.%d %s" % (*sys.version_info[:2], self.headers["X-Forwarded-Proto"])
                    self.send_response(200)
                    self.send_header("Content-Length", str(len(text)))
                    self.end_headers()
                    self.wfile.write(text.encode())
                def log_message(self, *arguments): pass
            http.server.HTTPServer(("127.0.0.1", int(os.environ["PORT"])), Page).serve_forever()
            """,
          ]
        ),
        (
          .ruby, 16994, "ruby server.rb",
          [
            ".ruby-version": older(.ruby),
            "server.rb": """
            require "socket"
            server = TCPServer.new("127.0.0.1", Integer(ENV["PORT"]))
            loop do
              client = server.accept
              nil while (line = client.gets) && line != "\\r\\n"
              text = "ruby #{RUBY_VERSION[/\\d+\\.\\d+/]} https"
              client.print "HTTP/1.1 200 OK\\r\\nContent-Length: #{text.bytesize}\\r\\n\\r\\n#{text}"
              client.close
            end
            """,
          ]
        ),
        (
          .elixir, 16995, "elixir server.exs",
          [
            "server.exs": """
            {:ok, socket} = :gen_tcp.listen(String.to_integer(System.fetch_env!("PORT")),
              [:binary, packet: :http_bin, active: false, reuseaddr: true, ip: {127, 0, 0, 1}])
            read = fn read, client ->
              case :gen_tcp.recv(client, 0, 5000) do
                {:ok, :http_eoh} -> :ok
                {:ok, _} -> read.(read, client)
                _ -> :ok
              end
            end
            serve = fn serve ->
              {:ok, client} = :gen_tcp.accept(socket)
              read.(read, client)
              text = "elixir " <> (System.version() |> String.split(".") |> Enum.take(2) |> Enum.join(".")) <> " https"
              :gen_tcp.send(client, "HTTP/1.1 200 OK\\r\\ncontent-length: #{byte_size(text)}\\r\\n\\r\\n" <> text)
              :gen_tcp.close(client)
              serve.(serve)
            end
            serve.(serve)
            """
          ]
        ),
      ]
      for (kind, port, start, files) in languages where Self.has(kind) {
        let name = "ct-\(kind.id)"
        var site = Site(name: name, folder: try folder(root, name, files), proxy: port)
        site.commands = [SiteCommand(name: "Server", command: start, runs: true)]
        site.environment = ["PORT": "\(port)"]
        #expect(await model.addSite(site))
        let wanted = "\(kind.id) \(older(kind)) https"
        #expect(await settled(wanted) { try await page(root, name) } == wanted, "\(kind.name)")
      }

      for (file, start) in [
        ("go.mod", "go run ."), ("Cargo.toml", "cargo run"),
        ("manage.py", "python3 manage.py runserver 127.0.0.1:$PORT"),
        ("config.ru", "bundle exec rackup --port $PORT"), ("mix.exs", "mix run --no-halt"),
      ] {
        let made = try folder(root, "ct-kind-\(file.prefix(2).lowercased())", [file: ""])
        let read = model.suggestion(for: made)
        #expect(read.commands?.map(\.command) == [start], "\(file)")
        #expect(read.proxy != nil && read.php == nil, "\(file)")
      }
      let page = try folder(root, "ct-front", ["package.json": "{}", "index.html": "front"])
      #expect(model.suggestion(for: page).proxy == nil)
      #expect(model.suggestion(for: page).commands == nil)
      let served = try folder(
        root, "ct-vite", ["package.json": #"{"scripts": {"dev": "vite"}}"#, "index.html": "x"])
      #expect(model.suggestion(for: served).proxy != nil)
      #expect(
        model.suggestion(for: served).environment?["__VITE_ADDITIONAL_SERVER_ALLOWED_HOSTS"]
          == ".local")
      let rails = try folder(root, "ct-rails", ["bin/rails": "", "package.json": "{}"])
      #expect(
        model.suggestion(for: rails).commands?.first?.command
          == "bin/rails server -b 127.0.0.1 -p $PORT")
      #expect(model.suggestion(for: rails).environment?["RAILS_DEVELOPMENT_HOSTS"] == ".local")
      let django = try folder(root, "ct-django", ["manage.py": "", ".venv/bin/python": ""])
      #expect(
        model.suggestion(for: django).commands?.first?.command
          == ".venv/bin/python manage.py runserver 127.0.0.1:$PORT")
      let composed = try folder(
        root, "CT_Composed", ["composer.json": "{}", "public/index.html": "x"])
      let read = model.suggestion(for: composed)
      #expect(read.name == "ct-composed" && read.webRoot == "public")
      #expect(read.php == model.phpLines.first && read.proxy == nil)
      if model.phpLines.count > 1, let older = model.phpLines.last {
        let pinned = try folder(
          root, "ct-pinned", ["index.php": "<?php", ".php-version": "\(older).9\n"])
        #expect(model.suggestion(for: pinned).php == older)
      }

      let started = try folder(root, "ct-go", ["go.mod": ""])
      var first = model.suggestion(for: started)
      let port = try #require(first.proxy)
      first.commands?[0].runs = nil
      first.environment = ["PORT": "\(port)", "CT_VALUE": "kept"]
      #expect(await model.addSite(first))
      #expect(model.suggestion(for: started).proxy != port)
      #expect(await model.duplicate(first, as: "ct-go-two"))
      let twin = try #require(self.site(model, "ct-go-two"))
      #expect(twin.proxy != nil && twin.proxy != port)
      #expect(twin.environment == ["PORT": "\(twin.proxy ?? 0)", "CT_VALUE": "kept"])
      #expect(twin.commands == first.commands)
    }
  }

  @Test(.enabled(if: has(.apache, .php)))
  func everyPHPLineUnderBothServersTakesValuesSwitchesAndLimits() async throws {
    try await withModel { model, root in
      let lines = model.phpLines
      let servers: [String?] = model.hasNginx ? [nil, "nginx"] : [nil]
      let tricky = "a b \"c\" 'd' \\e #f 50% $g é"
      let braces = "x${HOME}y"
      let siteName = { (line: String) in "ct-php\(line.replacing(".", with: ""))" }
      let small = root.appending(path: "small.bin")
      let big = root.appending(path: "big.bin")
      try Data(count: 600_000).write(to: small)
      try Data(count: 2_097_152).write(to: big)
      let post = { (file: URL) in
        [
          "--http1.1", "--request", "POST", "--header", "Content-Type: application/octet-stream",
          "--data-binary", "@\(file.path)",
        ]
      }
      let code = ["--output", "/dev/null", "--write-out", "%{http_code}"]
      for line in lines {
        let made = try folder(
          root, siteName(line), ["probe.php": Self.probePage, "worker.php": Self.workerPage])
        #expect(await model.addSite(Site(name: siteName(line), folder: made, php: line)), "\(line)")
        #expect(
          model.extensions(ofPHP: line).starts(with: PHP.switchable)
            || model.extensionNote(ofPHP: line)?.hasPrefix("Not yet made for PHP \(line)") == true,
          "\(line)")
      }
      for (round, server) in servers.enumerated() {
        let software = server == nil ? "Apache" : "nginx"
        for line in lines {
          await model.change(siteName(line)) {
            $0.server = server
            $0.environment = [
              "CT_VALUE": "\(software)-\(line)", "CT_TRICKY": tricky, "CT_BRACES": braces,
            ]
            $0.commands = [SiteCommand(name: "Worker", command: "php worker.php", runs: true)]
          }
          #expect(model.siteFailure == nil, "\(software), PHP \(line): \(model.siteFailure ?? "")")
        }
        for line in lines {
          let about: Comment = "\(software), PHP \(line)"
          let name = siteName(line)
          let seen = await awaited({ try await probe(root, name) }) {
            $0.software == software && $0.value == "\(software)-\(line)"
          }
          #expect(seen?.software == software, about)
          #expect(seen?.version == line, about)
          #expect(seen?.value == "\(software)-\(line)", about)
          #expect(seen?.tricky == tricky, about)
          #expect(seen?.braces == braces, about)
          #expect(seen?.https == "on", about)
          #expect(
            seen?.switches == PHP.switchable.map(model.extensions(ofPHP: line).contains), about)
          #expect(seen?.upload == "256M", about)
          #expect(seen?.keys.contains("default_bits = 2048") == true, about)
          let saved = try #require(site(model, name))
          let worker = try #require(saved.commands?.first)
          let log = model.logFolder.appending(path: "\(name)-worker.log")
          let wanted = "worker \(line) \(software)-\(line) [\(tricky)] [\(braces)]"
          let written = await awaited({ try self.lines(of: log) }) { $0.contains(wanted) }
          #expect(written?.contains(wanted) == true, "\(about): \(written ?? [])")
          #expect(model.status(of: worker, in: saved) == "Running", about)
          #expect(model.logSources.contains { $0.title == "\(name)-worker.log" }, about)
        }

        var options = model.phpOptions
        for isOn in [false, true] {
          for line in lines {
            for name in PHP.switchable { options.set(name, on: isOn, in: line) }
          }
          model.phpOptions = options
          for line in lines {
            let has = model.extensions(ofPHP: line)
            let wanted = PHP.switchable.map { isOn && has.contains($0) }
            let seen = await awaited({ try await probe(root, siteName(line)) }) {
              $0.switches == wanted
            }
            #expect(seen?.switches == wanted, "\(software), PHP \(line), switches \(isOn)")
          }
        }

        let memory = "\(77 + round)M"
        for line in lines {
          try "memory_limit = \(memory)\nmax_input_vars = 4321\n".write(
            to: model.extraSettings(ofPHP: line), atomically: true, encoding: .utf8)
        }
        model.applyEditedSettings()
        for line in lines {
          let about: Comment = "\(software), PHP \(line), php-extra.ini"
          let seen = await awaited({ try await probe(root, siteName(line)) }) {
            $0.memory == memory
          }
          #expect(seen?.memory == memory && seen?.inputs == "4321", about)
          let inTerminal = try await run(
            model.launcherFolder.appending(path: "php\(line)"),
            ["-r", "echo ini_get('memory_limit'), ' ', ini_get('max_execution_time');"])
          #expect(inTerminal == "\(memory) 0", about)
        }

        model.phpOptions.uploadMegabytes = 1
        for line in lines {
          let about: Comment = "\(software), PHP \(line), upload limit 1 MB"
          let name = siteName(line)
          let seen = await awaited({ try await probe(root, name) }) { $0.upload == "1M" }
          #expect(seen?.upload == "1M" && seen?.post == "1M", about)
          let refused = await settled("413", tries: server == nil ? 10 : 30) {
            await status(root, name, "/probe.php", post(big))
          }
          if server == nil {
            let said = (try? await page(root, name, "/probe.php", post(big))) ?? ""
            #expect(refused == "413", "\(about): \(said.prefix(200))")
          } else {
            #expect(refused == "413", about)
          }
          #expect(try await probe(root, name, post(small)).body == 600_000, about)
          if server != nil {
            let direct =
              code + ["--header", "Host: \(name).local"] + post(big)
              + ["http://127.0.0.1:\(Self.nginx)/probe.php"]
            #expect(try await curl(direct) == "413", about)
          }
        }
        model.phpOptions.uploadMegabytes = 256
        for line in lines {
          let seen = await awaited({ try await probe(root, siteName(line), post(big)) }) {
            $0.upload == "256M" && $0.body == 2_097_152
          }
          #expect(seen?.body == 2_097_152, "\(software), PHP \(line), upload limit 256 MB")
        }
      }

      let web = try #require(model.webService)
      let name = siteName(lines[0])
      let saved = try #require(site(model, name))
      let worker = try #require(saved.commands?.first)
      await web.toggle()
      let stopped = await awaited({ model.status(of: worker, in: saved) }) { $0 != "Running" }
      #expect(stopped == "Starts with the site")
      await web.toggle()
      let again = await awaited({ model.status(of: worker, in: saved) }) { $0 == "Running" }
      #expect(again == "Running")
      if let other = lines.last, other != lines[0] {
        await model.change(name) { $0.php = other }
        #expect(model.siteFailure == nil)
        let seen = await awaited({ try await probe(root, name) }) { $0.version == other }
        #expect(seen?.version == other)
        let log = model.logFolder.appending(path: "\(name)-worker.log")
        let written = await awaited(tries: 50, { try self.lines(of: log) }) {
          $0.contains { $0.hasPrefix("worker \(other) ") }
        }
        #expect(
          written?.contains { $0.hasPrefix("worker \(other) ") } == true,
          "the worker after its site moved to PHP \(other): \(written ?? [])")
      }
    }
  }

  @Test(.enabled(if: has(.apache, .nginx, .php) && installed.allInstalled("php").count > 1))
  func aDuplicateKeepsTheSetupAndASavedSetupComesBackWithTheFolder() async throws {
    try await withModel { model, root in
      let files = FileManager.default
      let older = model.phpLines[1]
      let rules = """
        location / {
          try_files $uri $uri/ /probe.php?$query_string;
        }
        location = /ping {
          return 204;
        }
        """
      let made = try folder(
        root, "ct-orig", ["public/probe.php": Self.probePage, "worker.php": Self.workerPage])
      var first = Site(
        name: "ct-orig", folder: made, extraNames: ["api.ct-orig.local"], webRoot: "public",
        php: older)
      (first.server, first.rules) = ("nginx", rules)
      first.environment = ["CT_VALUE": "s3cret-value", "CT_TRICKY": "kept"]
      let postgres = model.databaseServers.first { $0.kind == .postgresql }
      #expect(await model.addSite(first, newDatabaseOn: postgres), "\(model.siteFailure ?? "")")
      await model.change("ct-orig") {
        $0.commands = [
          SiteCommand(name: "Worker", command: "php worker.php", runs: true),
          SiteCommand(name: "Scheduler", command: "php worker.php"),
        ]
      }
      #expect(model.siteFailure == nil)
      let original = try #require(site(model, "ct-orig"))
      let hasCache = model.services.contains { $0.kind.category == .cache }
      #expect(original.cacheNumber == (hasCache ? 1 : nil))
      #expect((original.database != nil) == (postgres != nil))
      let wanted = "worker \(older) s3cret-value [kept] []"
      let ownLog = model.logFolder.appending(path: "ct-orig-worker.log")
      let own = await awaited({ try self.lines(of: ownLog) }) { $0.contains(wanted) }
      #expect(own?.contains(wanted) == true, "\(own ?? [])")

      #expect(await !model.duplicate(original, as: "ct-orig"))
      #expect(model.siteFailure == "Choose a name no site and no folder beside this one has.")
      #expect(await !model.duplicate(original, as: "Bad Name"))
      #expect(await model.duplicate(original, as: "ct-copy.local"), "\(model.siteFailure ?? "")")
      let copy = try #require(site(model, "ct-copy"))
      #expect(copy.folder.path == made.deletingLastPathComponent().appending(path: "ct-copy").path)
      #expect(copy.extraNames == [] && copy.shared == nil && copy.database == nil)
      #expect(copy.cacheNumber == (hasCache ? 2 : nil))
      #expect(copy.php == older && copy.server == "nginx" && copy.rules == rules)
      #expect(copy.webRoot == "public" && copy.environment == original.environment)
      #expect(copy.commands == original.commands)
      let seen = await awaited({ try await probe(root, "ct-copy") }) { $0.software == "nginx" }
      #expect(seen?.software == "nginx" && seen?.version == older)
      #expect(seen?.value == "s3cret-value")
      #expect(await status(root, "ct-copy", "/ping") == "204")
      #expect(await status(root, "ct-orig", "/ping") == "204")
      let copyLog = model.logFolder.appending(path: "ct-copy-worker.log")
      let launcher = model.launcherFolder.appending(path: "php")
      let lead = { (written: [String]?) in
        (self.changed(launcher)?.timeIntervalSince1970 ?? 0)
          - (Double(written?.last?.split(separator: " ").first ?? "") ?? 0)
      }
      let copied = await awaited(tries: 50, { try self.lines(of: copyLog) }) { $0.count > 1 }
      #expect(
        copied?.first == wanted,
        "the copy's worker started \(lead(copied)) s before `php` was written: \(copied ?? [])")

      let elsewhere = try folder(root, "anything", in: "elsewhere", ["index.html": "else"])
      #expect(await model.addSite(Site(name: "ct-else", folder: elsewhere)))
      #expect(await !model.duplicate(original, as: "ct-else"))
      let orphan = made.deletingLastPathComponent().appending(path: "ct-else")
      #expect(!files.fileExists(atPath: orphan.path))

      model.saveSetup(of: copy)
      #expect(model.siteFailure == nil)
      let file = copy.folder.appending(path: AppModel.setupFile)
      let text = try String(contentsOf: file, encoding: .utf8)
      #expect(!text.contains("s3cret-value"))
      #expect(
        try JSONDecoder().decode(SiteSetup.self, from: Data(text.utf8)) == SiteSetup(of: copy))
      await model.removeSite(copy)
      #expect(site(model, "ct-copy") == nil)
      #expect(await status(root, "ct-copy", "/ping") != "204")
      let read = model.suggestion(for: copy.folder)
      #expect(read.name == "ct-copy" && read.php == older && read.webRoot == "public")
      #expect(read.server == "nginx" && read.rules == rules && read.commands == copy.commands)
      #expect(read.environment == ["CT_VALUE": "", "CT_TRICKY": ""])
      #expect(read.extraNames == [] && read.database == nil && read.proxy == nil)
      let reply = await model.answer(
        ControlRequest(arguments: ["site", "add", copy.folder.path, "ct-back"], folder: root.path))
      #expect(reply.status == 0, "\(reply.text)")
      let back = try #require(site(model, "ct-back"))
      #expect(back.server == "nginx" && back.rules == rules && back.php == older)
      #expect(back.commands == copy.commands && back.environment == read.environment)
      let served = await awaited({ try await probe(root, "ct-back") }) { $0.software == "nginx" }
      #expect(served?.software == "nginx" && served?.version == older && served?.value == "")
      #expect(await status(root, "ct-back", "/ping") == "204")
      let backLog = model.logFolder.appending(path: "ct-back-worker.log")
      let restarted = await awaited(tries: 50, { try self.lines(of: backLog) }) { $0.count > 1 }
      #expect(
        restarted?.first == "worker \(older)  [] []",
        "the saved worker started \(lead(restarted)) s before `php` was written")
      #expect(
        restarted?.last?.contains("/programs/php-\(older).") == true,
        "the saved worker ran another PHP: \(restarted ?? [])")

      var app = Site(name: "ct-app", folder: elsewhere, proxy: 16992)
      app.commands = [SiteCommand(name: "Server", command: "node server.js")]
      app.environment = ["PORT": "16992", "CT_VALUE": "x"]
      model.saveSetup(of: app)
      let asApp = model.suggestion(for: elsewhere)
      #expect(asApp.name == "ct-app" && asApp.proxy != nil && asApp.commands == app.commands)
      #expect(asApp.environment == ["PORT": "\(asApp.proxy ?? 0)", "CT_VALUE": ""])
    }
  }

  @Test(.enabled(if: has(.apache, .php)))
  func aSiteIsClonedFromALocalGitRepository() async throws {
    try await withModel { model, root in
      let files = FileManager.default
      let pinned = try #require(model.phpLines.last)
      let git = URL(filePath: "/usr/bin/git")
      let quiet = ["GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1"]
      let work = try folder(
        root, "work", in: "git",
        [
          "public/index.php": "<?php echo 'cloned ', PHP_MAJOR_VERSION, '.', PHP_MINOR_VERSION;",
          ".php-version": "\(pinned)\n",
        ])
      let author = ["-c", "user.name=ct", "-c", "user.email=ct@example.test"]
      let commit = { (message: String) in
        _ = try await self.run(git, ["add", "--all"], in: work, adding: quiet)
        _ = try await self.run(
          git, author + ["commit", "--quiet", "--message", message], in: work, adding: quiet)
      }
      let bare = { (name: String) in
        let made = work.deletingLastPathComponent().appending(path: name)
        _ = try await self.run(
          git, ["clone", "--quiet", "--bare", work.path, made.path], adding: quiet)
        return made
      }
      _ = try await run(git, ["init", "--quiet"], in: work, adding: quiet)
      try await commit("first")
      let plain = try await bare("plain.git")

      let parent = root.appending(path: "cloned sites")
      let made = { (name: String, address: String, server: String?) in
        await model.createSite(
          named: name, from: .git(address), in: parent, php: nil, server: server,
          newDatabaseOn: nil)
      }
      #expect(await made("ct-cloned", plain.path, nil), "\(model.siteFailure ?? "")")
      #expect(model.siteWork == nil)
      let cloned = try #require(site(model, "ct-cloned"))
      #expect(cloned.folder.path == parent.appending(path: "ct-cloned").path)
      #expect(cloned.webRoot == "public" && cloned.php == pinned && cloned.server == nil)
      #expect(
        await settled("cloned \(pinned)") { try await page(root, "ct-cloned") }
          == "cloned \(pinned)")
      if model.hasNginx {
        #expect(
          await made("ct-by-url", plain.absoluteString, "nginx"), "\(model.siteFailure ?? "")")
        #expect(site(model, "ct-by-url")?.server == "nginx")
        #expect(
          await settled("cloned \(pinned)") { try await page(root, "ct-by-url") }
            == "cloned \(pinned)")
      }

      #expect(await !made("ct-cloned", plain.path, nil))
      #expect(model.siteFailure == "A site named ct-cloned already exists.")
      #expect(await !made("ct-gone", root.appending(path: "git/missing.git").path, nil))
      #expect(model.siteFailure != nil)
      #expect(!files.fileExists(atPath: parent.appending(path: "ct-gone").path))
      #expect(await !made("ct-dash", "--upload-pack=/usr/bin/true", nil))
      #expect(model.siteFailure == "That is not a Git address.")
      let there = parent.appending(path: "ct-there")
      try files.createDirectory(at: there, withIntermediateDirectories: true)
      #expect(await !made("ct-there", plain.path, nil))
      #expect(model.siteFailure == "ct-there already exists in that folder.")
      #expect(files.fileExists(atPath: there.path))
      #expect(site(model, "ct-gone") == nil && site(model, "ct-there") == nil)

      if model.hasNginx {
        var kept = Site(name: "ct-saved", folder: work, webRoot: "public", php: pinned)
        (kept.server, kept.rules) = ("nginx", "location = /ping {\n  return 204;\n}")
        kept.environment = ["CT_VALUE": "not saved"]
        model.saveSetup(of: kept)
        try await commit("setup")
        let saved = try await bare("saved.git")
        #expect(await made("ct-setup", saved.path, nil), "\(model.siteFailure ?? "")")
        let setup = try #require(site(model, "ct-setup"))
        #expect(setup.rules == kept.rules && setup.environment == ["CT_VALUE": ""])
        #expect(setup.php == pinned && setup.webRoot == "public")
        let answered = await status(root, "ct-setup", "/ping")
        #expect(setup.server == "nginx")
        #expect(answered == "204")
      }
    }
  }

  @Test(.enabled(if: has(.apache, .php) && (has(.postgresql) || has(.mysql) || has(.mariadb))))
  func aNewSiteGetsItsDatabaseOnEachServerAndEveryPHPLineConnects() async throws {
    try await withModel { model, root in
      let servers = model.databaseServers
      let cache = model.services.first { $0.kind.category == .cache }
      var made: [String] = []
      for server in servers {
        let name = "ct-on-\(server.id.filter { $0.isLetter || $0.isNumber })"
        let database = Connections.databaseName(for: name)
        let files = try folder(root, name, ["index.php": Self.connectPage])
        let isAdded = await model.addSite(
          Site(name: name, folder: files, php: model.phpLines.first), newDatabaseOn: server)
        #expect(isAdded, "\(server.title): \(model.siteFailure ?? "")")
        guard isAdded, let saved = site(model, name) else { continue }
        made.append(name)
        #expect(saved.database == SiteDatabase(server: server.id, name: database))
        #expect(server.status == "Running on port \(server.port)", "\(server.title)")
        #expect(
          try await ask(server, "SELECT 1", in: database) == "1", "\(server.title): \(database)")
        let listed = server.databases
        #expect(listed.contains(database), "\(server.title)")
        #expect(saved.cacheNumber == (cache == nil ? nil : made.count), "\(server.title)")
        let lines = model.connectionLines(for: saved)
        let driver = server.kind == .postgresql ? "pgsql" : server.kind.id
        for line in [
          "DB_CONNECTION=\(driver)", "DB_HOST=127.0.0.1", "DB_PORT=\(server.port)",
          "DB_DATABASE=\(database)", "DB_USERNAME=\(server.kind.user ?? "")", "DB_PASSWORD=",
        ] {
          #expect(lines.contains(line), "\(server.title): \(line) in \(lines)")
        }
        if let cache, cache.kind != .memcached {
          #expect(lines.contains("REDIS_DB=\(made.count)"), "\(server.title)")
          #expect(lines.contains("REDIS_PORT=\(cache.port)"), "\(server.title)")
        }
        let values = Dictionary(
          lines.compactMap { line -> (String, String)? in
            guard let cut = line.firstIndex(of: "=") else { return nil }
            return (String(line[..<cut]), String(line[line.index(after: cut)...]))
          }, uniquingKeysWith: { first, _ in first })
        for (turn, line) in model.phpLines.enumerated() {
          let web = model.hasNginx && turn % 2 == 1 ? "nginx" : nil
          await model.change(name) { ($0.php, $0.server, $0.environment) = (line, web, values) }
          #expect(model.siteFailure == nil, "\(server.title), PHP \(line)")
          let wanted = "connected \(database) \(server.port) \(line) \(web ?? "Apache")"
          let said = await settled(wanted, tries: 30) { try await page(root, name) }
          #expect(said == wanted, "\(server.title), PHP \(line)")
        }
      }
      #expect(made.count == servers.count)
      if cache != nil, made.count >= 3 {
        #expect(made.map { site(model, $0)?.cacheNumber } == Array(1...made.count))
        let gone = try #require(site(model, made[1]))
        let server = try #require(servers.first { $0.id == gone.database?.server })
        await model.removeSite(gone)
        await server.refreshDatabases()
        #expect(server.databases.contains(gone.database?.name ?? ""))
        let plain = try folder(root, "ct-plain", ["index.html": "plain"])
        #expect(await model.addSite(Site(name: "ct-plain", folder: plain)))
        #expect(site(model, "ct-plain")?.cacheNumber == 2)
        #expect(Set(model.sites.compactMap(\.cacheNumber)).count == model.sites.count)
      }
      if let server = servers.first(where: \.isRunning) {
        let before = server.databases
        #expect(await !model.addSite(Site(name: "pgweb", folder: root), newDatabaseOn: server))
        #expect(model.siteFailure == "pgweb.local is kept for the app's own tools.")
        await server.refreshDatabases()
        let left = server.databases
        #expect(left == before)
      }
    }
  }

  @Test(.enabled(if: has(.postgresql) || has(.mysql) || has(.mariadb)))
  func aBackupBringsADatabaseBackAndSevenDailyBackupsAreKept() async throws {
    try await withModel { model, root in
      let all = model.databaseServers
      let chosen = [
        all.first { $0.id == "mysql-8.4" } ?? all.first { $0.kind == .mysql },
        all.first { $0.kind == .mariadb }, all.first { $0.kind == .postgresql },
      ].compactMap(\.self)
      let first = root.appending(path: "first.sql")
      let second = root.appending(path: "second.sql")
      try Data("CREATE TABLE items (name varchar(40)); INSERT INTO items VALUES ('one');".utf8)
        .write(to: first)
      try Data("INSERT INTO items VALUES ('two'); CREATE TABLE later (id int);".utf8)
        .write(to: second)
      let count = "SELECT COUNT(*) FROM items"
      let isDaily = { (backup: Backup) in backup.file.lastPathComponent.hasSuffix("-daily.sql.gz") }
      for server in chosen {
        let about: Comment = "\(server.title)"
        #expect(await running(server), "\(server.title): \(server.status)")
        let tables =
          server.kind == .postgresql
          ? "SELECT string_agg(tablename, ',' ORDER BY tablename) FROM pg_tables "
            + "WHERE schemaname = 'public'"
          : "SELECT GROUP_CONCAT(table_name ORDER BY table_name) FROM information_schema.tables "
            + "WHERE table_schema = 'ct_back'"
        await server.createDatabase("ct_back")
        await server.loadDump(first, into: "ct_back")
        #expect(server.databaseFailure == nil, about)
        let file = try #require(await server.backUp("ct_back"), about)
        #expect(file.path.contains("/backups/\(server.id)/ct_back/"), about)
        await server.loadDump(second, into: "ct_back")
        #expect(try await ask(server, count, in: "ct_back") == "2", about)
        #expect(try await ask(server, tables, in: "ct_back") == "items,later", about)
        let kept = try #require(server.backups["ct_back"]?.first { $0.file == file }, about)
        await server.restore(kept, into: "ct_back")
        #expect(server.databaseFailure == nil, about)
        #expect(try await ask(server, count, in: "ct_back") == "1", about)
        #expect(try await ask(server, tables, in: "ct_back") == "items", about)
        let listed = server.backups["ct_back"] ?? []
        #expect(listed.count == 2, about)
        let before = try #require(
          listed.first { $0.file.lastPathComponent.hasSuffix("-before-restore.sql.gz") }, about)
        await server.restore(before, into: "ct_back")
        #expect(server.databaseFailure == nil, about)
        #expect(try await ask(server, count, in: "ct_back") == "2", about)
        #expect(try await ask(server, tables, in: "ct_back") == "items,later", about)
        #expect(server.backups["ct_back"]?.count == 3, about)
        #expect(server.backups["ct_back"]?.contains(where: isDaily) == false, about)
      }
      let day = { (number: Int) in
        Date(timeIntervalSince1970: 1_800_000_000 + 86_400 * Double(number))
      }
      for number in 0..<9 { await model.backUpDaily(on: day(number)) }
      await model.backUpDaily(on: day(8))
      for server in chosen {
        let listed = server.backups["ct_back"] ?? []
        #expect(listed.filter(isDaily).count == 7, "\(server.title)")
        #expect(listed.count == 10, "\(server.title)")
      }
      if let stopped = chosen.first {
        await stopped.toggle()
        #expect(!stopped.isRunning)
        let moment = Date.now
        await model.backUpDaily(on: day(9))
        stopped.refreshBackups(of: "ct_back")
        for server in chosen {
          let daily = (server.backups["ct_back"] ?? []).filter(isDaily)
          #expect(daily.count == 7, "\(server.title)")
          #expect(daily.first.map { $0.date < moment } == (server === stopped), "\(server.title)")
        }
      }
    }
  }

  @Test func aChosenServerSettingIsWhatTheServerReports() async throws {
    try await withModel { model, root in
      let current = { (id: String) in model.services.first { $0.id == id } }
      let choose = { (index: Int, option: String, id: String) in
        let service = try #require(current(id))
        let wanted = try #require(service.kind.options.first { $0.id == option })
        await model.setChoice(index, of: wanted, for: service)
        let changed = try #require(current(id))
        #expect(model.choice(of: wanted, for: changed) == index, "\(id) \(option)")
        return changed
      }
      let family = model.services.filter { $0.id == "mysql-8.4" || $0.kind == .mariadb }.map(\.id)
      for id in family {
        _ = try await choose(1, "largestQuery", id)
        var server = try await choose(1, "strictMode", id)
        #expect(!server.isRunning, "\(id)")
        #expect(await running(server), "\(id): \(server.status)")
        let both = "SELECT @@max_allowed_packet, @@sql_mode"
        #expect(try await ask(server, both) == "268435456\tNO_ENGINE_SUBSTITUTION", "\(id)")
        server = try await choose(2, "largestQuery", id)
        #expect(server.isRunning, "\(id) starts again by itself")
        #expect(await running(server), "\(id): \(server.status)")
        #expect(try await ask(server, both) == "1073741824\tNO_ENGINE_SUBSTITUTION", "\(id)")
        server = try await choose(0, "strictMode", id)
        #expect(await running(server), "\(id): \(server.status)")
        let strict =
          "SELECT @@max_allowed_packet, FIND_IN_SET('STRICT_TRANS_TABLES', @@sql_mode) > 0"
        #expect(try await ask(server, strict) == "1073741824\t1", "\(id)")
        let ofMemory = "SELECT @@innodb_buffer_pool_size, @@time_zone"
        #expect(try await ask(server, ofMemory) == "134217728\tSYSTEM", "\(id)")
        server = try await choose(1, "memoryForData", id)
        server = try await choose(1, "timeZone", id)
        #expect(await running(server), "\(id): \(server.status)")
        #expect(try await ask(server, ofMemory) == "536870912\t+00:00", "\(id)")
        let own = try #require(model.extraSettings(of: server))
        try "[mysqld]\ninnodb-buffer-pool-size = 256M\n[client]\ndefault_time_zone = x\n".write(
          to: own, atomically: true, encoding: .utf8)
        func words(_ words: String...) async -> ControlReply {
          await model.answer(ControlRequest(arguments: words, folder: "/"))
        }
        #expect(await words("restart", id).status == 0, "\(id)")
        server = try #require(current(id))
        #expect(await running(server), "\(id): \(server.status)")
        #expect(try await ask(server, ofMemory) == "268435456\t+00:00", "\(id)")
        let listed = await words("set", id).text
        #expect(
          listed.contains("memory-for-data\tmy-extra.cnf says 256M, which wins\t"), "\(listed)")
        #expect(listed.contains("time-zone\tutc\tsystem | utc\t"), "\(listed)")
        await server.stop()
      }
      for other in model.services where other.kind == .mysql && !family.contains(other.id) {
        for option in other.kind.options {
          #expect(model.choice(of: option, for: other) == 0, "\(other.id) \(option.id)")
        }
      }
      if let id = model.services.first(where: { $0.kind == .postgresql })?.id {
        var server = try await choose(1, "connections", id)
        #expect(await running(server), "\(id): \(server.status)")
        #expect(try await ask(server, "SHOW max_connections") == "200")
        server = try await choose(2, "connections", id)
        #expect(await running(server), "\(id): \(server.status)")
        #expect(try await ask(server, "SHOW max_connections") == "500")
        await server.stop()
      }
      for kind in [ServiceKind.valkey, .redis] {
        guard let id = model.services.first(where: { $0.kind == kind })?.id else { continue }
        for (index, bytes) in [(1, "268435456"), (2, "1073741824")] {
          let server = try await choose(index, "memory", id)
          #expect(await running(server), "\(id): \(server.status)")
          try #require(Self.testPorts.contains(server.port))
          let said = try await run(
            server.program.directory.appending(path: "bin/\(kind.id)-cli"),
            ["-p", "\(server.port)", "CONFIG", "GET", "maxmemory"])
          #expect(said == "maxmemory\n\(bytes)\n", "\(id)")
        }
      }
      if let id = model.services.first(where: { $0.kind == .memcached })?.id {
        for (index, bytes) in [(1, "268435456"), (2, "1073741824")] {
          let server = try await choose(index, "memory", id)
          #expect(await running(server), "\(id): \(server.status)")
          try #require(Self.testPorts.contains(server.port))
          let said = try await run(
            URL(filePath: "/bin/sh"),
            [
              "-c",
              "printf 'stats settings\\r\\nquit\\r\\n' | /usr/bin/nc 127.0.0.1 \(server.port)",
            ])
          #expect(said.contains("STAT maxbytes \(bytes)\r\n"), "\(id): \(said.prefix(80))")
        }
      }
      if let id = model.services.first(where: { $0.kind == .mailpit })?.id {
        for (index, argument) in [(1, "--max 5000"), (2, "--max 0")] {
          let server = try await choose(index, "kept", id)
          #expect(await running(server), "\(id): \(server.status)")
          guard case .running(let pid) = server.state else { continue }
          let said = try await run(URL(filePath: "/bin/ps"), ["-o", "args=", "-p", "\(pid)"])
          #expect(said.contains(argument), "\(id): \(said)")
        }
      }
    }
  }

  @Test(
    .enabled(
      if: has(.apache, .nginx, .php) && installed.allInstalled("php").count > 1
        && FileManager.default.fileExists(atPath: catalogFolder.path)))
  func aVersionThatSitesUseIsRemovedAndInstalledAgain() async throws {
    let own = ["httpd": 1, "nginx": 1, "php": 2, "postgresql": 1]
    try await withModel(own: own, catalog: true) { model, root in
      let files = FileManager.default
      let (newest, older) = (model.phpLines[0], model.phpLines[1])
      let olderVersion = try #require(model.phpVersions[older])
      let onApache = try folder(root, "ct-a", ["probe.php": Self.probePage])
      let onNginx = try folder(root, "ct-n", ["probe.php": Self.probePage])
      var second = Site(name: "ct-n", folder: onNginx, php: newest)
      second.server = "nginx"
      #expect(await model.addSite(Site(name: "ct-a", folder: onApache, php: older)))
      #expect(await model.addSite(second), "\(model.siteFailure ?? "")")
      #expect(await seen(root, "ct-a") { $0.version == older }?.software == "Apache")
      #expect(await seen(root, "ct-n") { $0.version == newest }?.software == "nginx")

      let web = try #require(model.webService)
      let nginx = try #require(model.services.first { $0.kind == .nginx })
      #expect(model.users(of: .php, version: olderVersion) == ["ct-a.local"])
      #expect(model.canRemove(.php, version: olderVersion))
      #expect(model.users(of: .nginx, version: nginx.version) == ["ct-n.local"])
      #expect(!model.canRemove(.nginx, version: nginx.version))
      #expect(model.users(of: .apache, version: web.version) == ["ct-a.local", "ct-n.local"])
      #expect(!model.canRemove(.apache, version: web.version))
      await model.remove(.nginx, version: nginx.version)
      await model.remove(.apache, version: web.version)
      #expect(model.hasNginx && model.webService === web && web.isRunning)
      #expect(files.fileExists(atPath: nginx.program.directory.path))
      #expect(files.fileExists(atPath: web.program.directory.path))
      #expect(try await probe(root, "ct-n").software == "nginx")

      try "memory_limit = 99M\n".write(
        to: model.extraSettings(ofPHP: older), atomically: true, encoding: .utf8)
      model.applyEditedSettings()
      model.phpOptions.set("apcu", on: false, in: older)
      let tuned = await seen(root, "ct-a") { $0.memory == "99M" && !$0.apcu }
      #expect(tuned?.memory == "99M" && tuned?.apcu == false)
      let port = PHP.port(of: older, base: Self.phpBase)
      #expect(somethingListens(on: port))
      await model.remove(.php, version: olderVersion)
      #expect(model.phpLines == [newest] && model.selection == .home)
      #expect(!files.fileExists(atPath: root.appending(path: "programs/php-\(olderVersion)").path))
      #expect(Self.installed.allInstalled("php").contains { $0.version == olderVersion })
      #expect(await settled("503") { await status(root, "ct-a", "/probe.php") } == "503")
      #expect(!somethingListens(on: port))
      #expect(try await probe(root, "ct-n").version == newest)
      #expect(model.offer(forPHP: older) != nil)
      await model.change("ct-a") { $0.environment = ["CT_VALUE": "late"] }
      #expect(model.siteFailure == "PHP \(older) is not installed.")
      await model.change("ct-n") { $0.environment = ["CT_VALUE": "fine"] }
      #expect(model.siteFailure == nil)
      #expect(await seen(root, "ct-n") { $0.value == "fine" }?.value == "fine")
      #expect(
        files.fileExists(atPath: PHP.extraSettings(of: older, in: Locations(root: root)).path))
      let broken = try #require(site(model, "ct-a"))
      await model.installPHP(for: broken)
      #expect(model.installFailure == nil && model.phpLines == [newest, older])
      #expect(model.selection == .site("ct-a"))
      let back = await seen(root, "ct-a") { $0.version == older }
      #expect(back?.version == older && back?.memory == "99M" && back?.apcu == false)
      #expect(back?.imagick == true)

      await model.change("ct-n") { $0.server = nil }
      #expect(model.canRemove(.nginx, version: nginx.version))
      await model.remove(.nginx, version: nginx.version)
      #expect(!model.hasNginx && !somethingListens(on: Self.nginx))
      #expect(!files.fileExists(atPath: nginx.program.directory.path))
      #expect(await seen(root, "ct-n") { $0.software == "Apache" }?.software == "Apache")
      await model.change("ct-n") { $0.server = "nginx" }
      #expect(model.siteFailure == "nginx is not installed.")
      #expect(site(model, "ct-n")?.server == nil)
      let nginxOffer = try #require(model.offers.first { $0.kind == .nginx })
      await model.install(nginxOffer)
      #expect(model.installFailure == nil && model.hasNginx)
      await model.change("ct-n") { $0.server = "nginx" }
      #expect(model.siteFailure == nil)
      #expect(await seen(root, "ct-n") { $0.software == "nginx" }?.software == "nginx")
      #expect(await seen(root, "ct-a") { $0.software == "Apache" }?.version == older)

      if let postgres = model.databaseServers.first(where: { $0.kind == .postgresql }) {
        let (id, version) = (postgres.id, postgres.version)
        #expect(await running(postgres), "\(postgres.status)")
        await postgres.createDatabase("ct_kept")
        await model.change("ct-a") { $0.database = SiteDatabase(server: id, name: "ct_kept") }
        #expect(model.users(of: .postgresql, version: version) == ["ct-a.local"])
        #expect(model.canRemove(.postgresql, version: version))
        let linked = try #require(site(model, "ct-a"))
        #expect(model.connectionLines(for: linked).contains("DB_DATABASE=ct_kept"))
        await model.remove(.postgresql, version: version)
        #expect(model.databaseServers.isEmpty && !somethingListens(on: postgres.port))
        let saved = try files.contentsOfDirectory(
          atPath: root.appending(path: "backups/\(id)/ct_kept").path)
        #expect(saved.contains { $0.hasSuffix("-removed.sql.gz") })
        #expect(!files.fileExists(atPath: postgres.program.directory.path))
        #expect(
          files.fileExists(atPath: root.appending(path: "services/\(id)/data/PG_VERSION").path))
        #expect(site(model, "ct-a")?.database == SiteDatabase(server: id, name: "ct_kept"))
        #expect(!model.connectionLines(for: linked).contains { $0.hasPrefix("DB_") })
        let offer = try #require(model.offers.first { $0.kind == .postgresql })
        await model.install(offer)
        let again = try #require(model.databaseServers.first { $0.id == id })
        #expect(model.installFailure == nil && !again.isRunning)
        #expect(await running(again), "\(again.status)")
        await again.refreshDatabases()
        #expect(again.databases.contains("ct_kept"))
        #expect(model.connectionLines(for: linked).contains("DB_PORT=\(again.port)"))
      }

      for name in ["ct-a", "ct-n"] {
        let served = try #require(site(model, name))
        await model.removeSite(served)
      }
      let last = try #require(model.webService)
      #expect(model.canRemove(.apache, version: last.version))
      await model.remove(.apache, version: last.version)
      #expect(model.webService == nil && !model.hasNginx)
      #expect(!somethingListens(on: Self.http) && !somethingListens(on: Self.https))
      #expect(await !model.addSite(Site(name: "ct-a", folder: onApache, php: older)))
      let apacheOffer = try #require(model.offers.first { $0.kind == .apache })
      await model.install(apacheOffer)
      #expect(model.installFailure == nil && model.webService != nil && model.hasNginx)
      #expect(await model.addSite(Site(name: "ct-a", folder: onApache, php: older)))
      #expect(await seen(root, "ct-a") { $0.version == older }?.memory == "99M")
    }
  }

  @Test(
    .enabled(
      if: has(.apache, .php, .adminer, .phpMyAdmin) && (has(.mysql) || has(.mariadb))))
  func aDatabaseOpensInTheChosenToolAndTheCacheToolKnowsEveryCacheServer() async throws {
    try await withModel { model, root in
      let family = model.services.filter { $0.kind == .mysql || $0.kind == .mariadb }
      let config = root.appending(path: "services/phpmyadmin/config.inc.php")
      let trusting = [
        "--fail", "--location", "--cacert", root.appending(path: "certs/authority.pem").path,
      ]
      let at = { (name: String) in ["--resolve", "\(name).local:\(Self.https):127.0.0.1"] }
      #expect(!model.opensInPHPMyAdmin && !model.canOpenPHPMyAdmin)
      #expect(model.toolRows.filter(\.isInstalled).count == model.toolRows.count)
      for (index, server) in family.enumerated() {
        let about: Comment = "\(server.title)"
        model.opensInPHPMyAdmin = false
        #expect(model.databaseTool(for: server) == "Adminer", about)
        let first = await model.databaseLink(for: server, database: "ct_tool")
        #expect(
          first?.absoluteString
            == "https://adminer.local:\(Self.https)/\(server.id)?db=ct_tool", about)
        model.opensInPHPMyAdmin = true
        #expect(model.databaseTool(for: server) == "phpMyAdmin", about)
        let second = await model.databaseLink(for: server, database: "ct_tool")
        #expect(
          second?.absoluteString
            == "https://phpmyadmin.local:\(Self.https)/index.php?route=/database/structure"
            + "&server=\(index + 1)&db=ct_tool", about)
        let written = try String(contentsOf: config, encoding: .utf8)
        let entry =
          "$cfg['Servers'][\(index + 1)] = ['verbose' => '\(server.title)', "
          + "'host' => '127.0.0.1', 'port' => \(server.port),"
        #expect(written.contains(entry), about)
      }
      if let postgres = model.services.first(where: { $0.kind == .postgresql }) {
        let hasPgweb = model.services.contains { $0.kind == .pgweb }
        for isOn in [false, true] {
          model.opensInPHPMyAdmin = isOn
          #expect(model.databaseTool(for: postgres) == (hasPgweb ? "pgweb" : "Adminer"))
        }
        let link = await model.adminerLink(for: postgres, database: "ct_tool")
        #expect(
          link?.absoluteString
            == "https://adminer.local:\(Self.https)/\(postgres.id)?db=ct_tool")
      }

      let last = try #require(family.last)
      #expect(await running(last), "\(last.status)")
      #expect(model.canOpenPHPMyAdmin)
      let dump = root.appending(path: "tool.sql")
      try Data("CREATE TABLE ct_seen (id int);".utf8).write(to: dump)
      await last.createDatabase("ct_tool")
      await last.loadDump(dump, into: "ct_tool")
      #expect(last.databaseFailure == nil)
      model.opensInPHPMyAdmin = true
      let inPHPMyAdmin = try #require(await model.databaseLink(for: last, database: "ct_tool"))
      let tables = await settled("found", tries: 30) {
        try await curl(trusting + at("phpmyadmin") + [inPHPMyAdmin.absoluteString])
          .contains("ct_seen") ? "found" : "not shown"
      }
      #expect(tables == "found", "\(last.title) in phpMyAdmin")
      #expect(await model.phpMyAdminLink()?.query() == "route=/&server=\(family.count)")
      model.opensInPHPMyAdmin = false
      let inAdminer = try #require(await model.databaseLink(for: last, database: "ct_tool"))
      let jar = root.appending(path: "cookies").path
      let shown = await settled("found", tries: 30) {
        try await curl(
          trusting + at("adminer") + ["-c", jar, "-b", jar, inAdminer.absoluteString]
        ).contains("select=ct_seen") ? "found" : "not shown"
      }
      #expect(shown == "found", "\(last.title) in Adminer")
      let moved = try #require(await model.setPort(16954, of: last))
      #expect(moved.port == 16954)
      #expect(try String(contentsOf: config, encoding: .utf8).contains("'port' => 16954,"))
      let known = try String(
        contentsOf: root.appending(path: "services/adminer/servers.json"), encoding: .utf8)
      #expect(known.contains("\"port\":\"16954\""))
      #expect(await running(moved), "\(moved.status)")
      let after = try #require(await model.databaseLink(for: moved, database: "ct_tool"))
      #expect(after.path() == "/\(moved.id)")
      await moved.stop()

      guard model.toolPrograms["phpcacheadmin"] != nil else { return }
      let caches = model.services.filter { $0.kind.category == .cache }
      let named = { (settings: [String: String]?, group: String, index: Int) in
        ["NAME", "HOST", "PORT"].map { settings?["PCA_\(group)_\(index)_\($0)"] ?? "" }
      }
      let check = { (tool: Site?) in
        let stores = model.services.filter { $0.kind == .valkey || $0.kind == .redis }
        for (index, server) in stores.enumerated() {
          #expect(
            named(tool?.environment, "REDIS", index) == [
              server.title, "127.0.0.1", "\(server.port)",
            ])
        }
        for server in model.services where server.kind == .memcached {
          #expect(
            named(tool?.environment, "MEMCACHED", 0) == [
              server.title, "127.0.0.1", "\(server.port)",
            ])
        }
        #expect(tool?.environment?["PCA_REDIS_\(stores.count)_PORT"] == nil)
      }
      check(model.webTool(.phpCacheAdmin))
      await model.setNames(["caches.local"], of: .phpCacheAdmin)
      #expect(model.toolFailure == nil)
      #expect(
        model.webTool(.phpCacheAdmin)?.environment?["PCA_ALLOWEDHOSTS"]
          == #"["phpcacheadmin.local","caches.local"]"#)
      let renamed = "https://caches.local:\(Self.https)/?dashboard=redis"
      let atName = await settled("shown", tries: 30) {
        try await curl(trusting + at("caches") + [renamed]).contains("phpCacheAdmin")
          ? "shown" : "not shown"
      }
      #expect(atName == "shown")
      let stores = caches.filter { $0.kind != .memcached }
      for (index, server) in stores.enumerated() {
        #expect(await running(server), "\(server.title): \(server.status)")
        try #require(Self.testPorts.contains(server.port))
        _ = try await run(
          server.program.directory.appending(path: "bin/\(server.kind.id)-cli"),
          ["-p", "\(server.port)", "SET", "ct:\(server.kind.id)", "yes"])
        let address = "https://phpcacheadmin.local:\(Self.https)/?dashboard=redis&server=\(index)"
        let page = await awaited(
          tries: 30, { try await curl(trusting + at("phpcacheadmin") + [address]) }
        ) {
          $0.contains("ct:\(server.kind.id)")
        }
        #expect(page?.contains("ct:\(server.kind.id)") == true, "\(server.title) in phpCacheAdmin")
        for other in stores where other.kind != server.kind {
          #expect(page?.contains("ct:\(other.kind.id)") == false, "\(server.title)")
        }
        if stores.count > 1 { #expect(page?.contains(server.title) == true, "\(server.title)") }
      }
      if let memcached = caches.first(where: { $0.kind == .memcached }) {
        #expect(await running(memcached), "\(memcached.status)")
        let address = "https://phpcacheadmin.local:\(Self.https)/?dashboard=memcached"
        let page = try? await curl(trusting + at("phpcacheadmin") + [address])
        let words = (page ?? "").replacing(/<[^>]+>/, with: " ").split(separator: " ")
        #expect(
          page?.contains(memcached.version) == true,
          "Memcached in phpCacheAdmin: \(words.prefix(120).joined(separator: " "))")
      }
      if let second = stores.last {
        let moved = try #require(await model.setPort(16960, of: second))
        check(model.webTool(.phpCacheAdmin))
        #expect(await running(moved), "\(moved.status)")
        _ = try await run(
          moved.program.directory.appending(path: "bin/\(moved.kind.id)-cli"),
          ["-p", "16960", "SET", "ct:moved", "yes"])
        let address =
          "https://phpcacheadmin.local:\(Self.https)/?dashboard=redis&server=\(stores.count - 1)"
        let page = await awaited(
          tries: 30, { try await curl(trusting + at("phpcacheadmin") + [address]) }
        ) {
          $0.contains("ct:moved")
        }
        #expect(page?.contains("ct:moved") == true, "\(moved.title) on its new port")
      }
    }
  }
  @Test(.enabled(if: has(.apache, .php, .composer)))
  func aCopiedProjectIsSetUpInOneGo() async throws {
    try await withModel { model, root in
      let project = try folder(
        root, "ct-setup",
        [
          "public/index.php": "<?php echo 'set';", "composer.json": "{}", "artisan": "",
          ".env.example": "APP_KEY=kept\n", "vendor/laravel/horizon/composer.json": "{}",
        ])
      var suggested = model.suggestion(for: project)
      suggested.environment = ["COMPOSER_HOME": root.appending(path: "composer home").path]
      #expect(await model.addSite(suggested))
      let site = try #require(self.site(model, "ct-setup"))
      #expect(model.suggestedCommands(for: site).map(\.name).contains("Horizon"))
      #expect(
        model.setupSteps(for: site).map(\.command) == [
          "cp .env.example .env", "composer install", "php artisan migrate --no-interaction",
        ])
      try await AppTests().snapshot(
        SetupSheet(model: model, site: site), named: "site-setup", width: 560, height: 560)
      let reply = await model.answer(
        ControlRequest(arguments: ["site", "setup", "ct-setup"], folder: root.path))
      #expect(reply.text == "ok\tcp .env.example .env\nok\tcomposer install", "\(reply.text)")
      let files = FileManager.default
      #expect(files.fileExists(atPath: project.appending(path: "vendor/autoload.php").path))
      #expect(files.fileExists(atPath: project.appending(path: ".env").path))
      #expect(
        model.setupSteps(for: site).map(\.command) == ["php artisan migrate --no-interaction"])
    }
  }

  @Test(.enabled(if: has(.apache)))
  func aFolderThatAppearsInTheProjectsFolderBecomesASite() async throws {
    try await withModel { model, root in
      #expect(ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil)
      let projects = root.appending(path: "projects")
      _ = try folder(root, "ct-there", ["index.html": "there before"])
      model.defaults.set(projects.path, forKey: "projectsFolder")
      await model.addNewProjectFolders()
      #expect(model.sites.isEmpty)
      model.setAddsProjectFolders(true)
      await model.addNewProjectFolders()
      #expect(model.sites.isEmpty)

      let empty = try folder(root, "ct-later", [:])
      _ = try folder(root, "Not A Name", ["index.html": "no"])
      await model.addNewProjectFolders()
      #expect(model.sites.isEmpty && model.siteFailure == nil)
      try Data("came later".utf8).write(to: empty.appending(path: "index.html"))
      model.selection = .home
      await model.addNewProjectFolders()
      #expect(model.sites.map(\.name) == ["ct-later"] && model.selection == .home)
      #expect(await settled("came later") { try await page(root, "ct-later") } == "came later")

      await model.removeSite(try #require(site(model, "ct-later")))
      await model.addNewProjectFolders()
      #expect(model.sites.isEmpty)
      _ = try folder(root, "ct-app", ["package.json": "{}"])
      await model.addNewProjectFolders()
      let app = try #require(site(model, "ct-app"))
      #expect(app.proxy != nil && model.status(of: app).text == "Stopped")
      model.setAddsProjectFolders(false)
      _ = try folder(root, "ct-off", ["index.html": "off"])
      await model.addNewProjectFolders()
      #expect(model.sites.map(\.name) == ["ct-app"])
    }
  }

  @Test(.enabled(if: has(.apache)))
  func aWorktreeIsListedAsABranchAndServed() async throws {
    try await withModel { model, root in
      let project = try folder(root, "ct-tree", ["index.html": "main"])
      let tree = try folder(root, "ct-tree-fix", in: "trees", ["index.html": "the fix"])
      #expect(await model.addSite(model.suggestion(for: project)))
      let site = try #require(site(model, "ct-tree"))
      #expect(model.branches(of: site).isEmpty)
      await model.followWorktrees()
      _ = try folder(
        root, "ct-tree",
        [
          ".git/worktrees/fix/gitdir": "\(tree.path)/.git\n",
          ".git/worktrees/fix/HEAD": "ref: refs/heads/fix/login\n",
        ])
      let branch = try #require(model.branches(of: site).first)
      #expect(branch.title == "fix/login" && branch.address == "fix-login.ct-tree.local")
      #expect(
        model.address(of: branch)?.absoluteString == "https://fix-login.ct-tree.local:\(Self.https)"
      )
      await model.followWorktrees()
      #expect(await settled("the fix") { try await page(root, "fix-login.ct-tree") } == "the fix")
      model.selection = .site(site.name)
      try await AppTests().snapshot(
        MainView(model: model), named: "main-site-branches", width: 1000, height: 3000)
      await model.stop(site)
      #expect(await status(root, "fix-login.ct-tree") == "503")
    }
  }

  @Test(.enabled(if: has(.apache)))
  func aSleepingSiteStartsAtItsFirstRequest() async throws {
    try await withModel { model, root in
      let project = try folder(root, "ct-nap", ["index.html": "awake"])
      #expect(await model.addSite(model.suggestion(for: project)))
      let ask = { (words: [String]) in
        await model.answer(ControlRequest(arguments: words, folder: root.path))
      }
      #expect(await ask(["site", "sleeps", "ct-nap", "maybe"]).status == 64)
      #expect(await ask(["site", "sleeps", "ct-nap", "on"]).status == 0)
      var site = try #require(site(model, "ct-nap"))
      #expect(site.sleeps == true)
      #expect(await settled("awake") { try await page(root, "ct-nap") } == "awake")
      await model.sleepIdleSites()
      #expect(model.status(of: site).text == "Running")

      model.sleepAfter = 0
      await model.sleepIdleSites()
      #expect(model.status(of: site).text == "Sleeping: starts at the first request")
      #expect(model.status(of: site).level == .sleeping)
      model.selection = .site(site.name)
      try await AppTests().snapshot(
        MainView(model: model), named: "main-site-sleeping", width: 1000, height: 1300)
      model.sleepAfter = 600
      #expect(await status(root, "ct-nap", "/a?b=1") == "307")
      #expect(model.status(of: site).text == "Running")
      #expect(await settled("awake") { try await page(root, "ct-nap") } == "awake")

      model.sleepAfter = 0
      await model.sleepIdleSites()
      #expect(try await page(root, "ct-nap", "/", ["--location"]) == "awake")
      await model.stop(site)
      #expect(model.status(of: site).text == "Stopped")
      #expect(await status(root, "ct-nap") == "503")
      await model.sleepIdleSites()
      await model.start(site)
      #expect(await settled("awake") { try await page(root, "ct-nap") } == "awake")
      await model.stopAll()
      #expect(model.heldSites == ["ct-nap"])
      await model.start(site)
      #expect(model.heldSites.isEmpty)
      #expect(await settled("awake") { try await page(root, "ct-nap") } == "awake")
      #expect(await ask(["site", "sleeps", "ct-nap", "off"]).status == 0)
      site = try #require(self.site(model, "ct-nap"))
      await model.stop(site)
      #expect(site.sleeps == nil && model.status(of: site).text == "Stopped")
      #expect(await status(root, "ct-nap") == "503")
    }
  }

  @Test(.enabled(if: has(.apache, .php)))
  func theQueriesAndCallsOfARequestAreRecorded() async throws {
    try await withModel { model, root in
      let page = """
        <?php
        $db = new PDO('sqlite::memory:');
        $db->exec('CREATE TABLE t (id int)');
        $found = $db->prepare("SELECT id\\n FROM t WHERE id = ?");
        $found->execute([1]);
        @file_get_contents('http://127.0.0.1:9/none');
        echo 'traced ', isset($_COOKIE['XDEBUG_TRACE']) ? 'yes' : 'no';
        """
      let project = try folder(root, "ct-traced", ["index.php": page])
      #expect(await model.addSite(model.suggestion(for: project)))
      let site = try #require(site(model, "ct-traced"))
      let ask = { try await self.page(root, "ct-traced", "/?a=1", ["--cookie", "own=1"]) }
      #expect(await settled("traced no") { try await ask() } == "traced no")
      #expect(model.canRecord(site) && !model.records(site))
      await model.collectRequests()

      model.setRecords(site, true)
      #expect(await settled("traced yes") { try await ask() } == "traced yes")
      let isWhole = { (request: RequestTrace) in request.calls.count == 3 }
      let kept: [RequestTrace]? = await awaited {
        await model.collectRequests()
        return model.recordedRequests[site.name] ?? []
      } until: { (found: [RequestTrace]) in
        found.contains(where: isWhole)
      }
      let request = try #require(kept?.last(where: isWhole))
      #expect(request.method == "GET" && request.path == "/?a=1" && request.status == 200)
      #expect(
        request.calls.map(\.text) == [
          "CREATE TABLE t (id int)", "SELECT id FROM t WHERE id = ?", "http://127.0.0.1:9/none",
        ])
      #expect(request.calls.map(\.isQuery) == [true, true, false])
      #expect(request.calls.map(\.place) == ["index.php:3", "index.php:5", "index.php:6"])
      #expect(RequestsSection.counts(of: request) == "2 queries, 1 call")
      let left = try FileManager.default.contentsOfDirectory(atPath: model.traceFolder.path)
      #expect(left.isEmpty)
      model.selection = .site(site.name)
      try await AppTests().snapshot(
        MainView(model: model), named: "main-site-recorded", width: 1000, height: 3000)
      try await AppTests().snapshot(
        RequestSheet(request: request), named: "site-request", width: 640, height: 520)

      model.setRecords(site, false)
      #expect(await settled("traced no") { try await ask() } == "traced no")
      #expect(model.recordedRequests[site.name] == nil)

      func queries(_ words: String...) async -> ControlReply {
        await model.answer(
          ControlRequest(arguments: ["site", "queries", "ct-traced"] + words, folder: "/"))
      }
      let off = await queries()
      #expect(off.text.contains("  /\t") && off.text.contains("Recording\toff: "), "\(off.text)")
      model.recordingLimit = .seconds(6)
      let on = await queries("on")
      #expect(on.status == 0 && model.records(site), "\(on.text)")
      #expect(await settled("traced yes") { try await ask() } == "traced yes")
      let known: String? = await awaited {
        await queries().text
      } until: {
        $0.contains("\t2 queries\t1 other calls")
      }
      let told = try #require(known)
      #expect(told.contains("\tindex.php:5\tSELECT id FROM t WHERE id = ?"), "\(told)")
      let answer = try #require(await queries().json)
      let value = try JSONSerialization.jsonObject(with: Data(answer.utf8)) as? [String: Any]
      let requests = value?["recorded"] as? [[String: Any]]
      #expect(requests?.contains { ($0["statements"] as? [Any])?.count == 3 } == true)
      let ended = await awaited {
        model.records(site)
      } until: {
        !$0
      }
      #expect(ended == false && model.recordedRequests[site.name]?.isEmpty == false)
      #expect(await queries().text.contains("SELECT id FROM t WHERE id = ?"))
      #expect(await queries("on").status == 0 && model.recordedRequests[site.name] == nil)
      #expect(await queries("off").status == 0 && !model.records(site))
      await model.change(site.name) { $0.proxy = 16999 }
      let refused = await queries("on")
      #expect(refused.status == 1 && refused.text.contains("a server of its own"))
      #expect(await queries().status == 0)
      let folderStays = await awaited {
        FileManager.default.fileExists(atPath: model.traceFolder.path)
      } until: {
        !$0
      }
      #expect(folderStays == false)
    }
  }
}
