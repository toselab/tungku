import Foundation
import Testing

@testable import Core

let builtPrograms = ProcessInfo.processInfo.environment["DEV_DATA_ROOT"].map {
  Locations(root: URL(filePath: $0))
}

@Suite struct ServiceKindTests {
  let root = FileManager.default.temporaryDirectory
    .appending(path: "c t \(UUID().uuidString.prefix(8))")

  func makeProgram(_ folder: String) throws {
    try FileManager.default.createDirectory(
      at: root.appending(path: "programs/\(folder)"), withIntermediateDirectories: true)
  }

  @Test func findsTheNewestInstalledVersion() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let locations = Locations(root: root)
    #expect(locations.installed("valkey") == nil)
    for folder in ["valkey-9.2.2", "valkey-9.10.0", "valkeyx-99.0.0"] { try makeProgram(folder) }
    let program = try #require(locations.installed("valkey"))
    #expect(program.version == "9.10.0")
    #expect(program.majorVersion == "9")
    #expect(program.directory.lastPathComponent == "valkey-9.10.0")
  }

  @Test func readsThePortFromSettingsGivenAsText() throws {
    let name = "core-tests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    #expect(ServiceKind.valkey.port(in: defaults) == 6379)
    defaults.set("16381", forKey: "valkeyPort")
    #expect(ServiceKind.valkey.port(in: defaults) == 16381)
    defaults.set("70000", forKey: "valkeyPort")
    #expect(ServiceKind.valkey.port(in: defaults) == 6379)
  }

  @Test func keepsTheNewestVersionOfEachLine() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let locations = Locations(root: root)
    for version in ["8.4.2", "8.4.13.1", "9.7.4.1", "8.0.46"] {
      try FileManager.default.createDirectory(
        at: locations.programs.appending(path: "mysql-\(version)"),
        withIntermediateDirectories: true)
    }
    let installed = ServiceKind.mysql.installed(in: locations)
    #expect(installed.map(\.version) == ["9.7.4.1", "8.4.13.1", "8.0.46"])
    #expect(installed.map(ServiceKind.mysql.instance) == ["mysql-9.7", "mysql-8.4", "mysql-8.0"])
    let command = ServiceKind.mysql.command(installed[1], port: 16390, in: locations)
    #expect(command.workingDirectory == root.appending(path: "services/mysql-8.4/data"))
    #expect(command.arguments.contains("--disable-log-bin"))
  }

  @Test func listensOnThisMacOnly() {
    let locations = Locations(root: root)
    let program = InstalledProgram(
      name: "valkey", version: "9.2.2", directory: root.appending(path: "programs/valkey-9.2.2"))
    let command = ServiceKind.valkey.command(program, port: 16390, in: locations)
    #expect(
      command.arguments == [
        "--port", "16390", "--bind", "127.0.0.1", "-::1", "--databases", "32",
      ])
    #expect(command.workingDirectory == root.appending(path: "services/valkey-9/data"))
    #expect(command.port == 16390)
    #expect(command.pidFile == root.appending(path: "run/valkey-9.pid"))
    #expect(ServiceKind.valkey.title(program) == "Valkey 9")
    #expect(ServiceKind.meilisearch.line(ofVersion: "1.60.1") == "1")
    let memcached = InstalledProgram(name: "memcached", version: "1.6.40", directory: root)
    #expect(ServiceKind.memcached.title(memcached) == "Memcached 1.6")
    #expect(Set(ServiceKind.all.map(\.defaultPort)).count == ServiceKind.all.count)
  }

  @Test(.enabled(if: builtPrograms?.installed("valkey") != nil))
  func startsAnswersSurvivesARelaunchAndStops() async throws {
    let program = try #require(builtPrograms?.installed("valkey"))
    let port = 16391
    let locations = Locations(root: root)
    let command = ServiceKind.valkey.command(program, port: port, in: locations)
    var sameAddress = command
    sameAddress.pidFile = nil
    let service = ServiceProcess(command)
    let second = ServiceProcess(sameAddress)
    let relaunched = ServiceProcess(command)
    do {
      try await service.start()
      let pid = try #require(await pid(of: service))
      #expect(try await answer(program, port, "PING") == "PONG")
      #expect(try ask(program, port, "SET", "slice", "kept") == "OK")
      await #expect(throws: ServiceError.portInUse(port)) { try await second.start() }

      let pidFile = try #require(command.pidFile)
      let cleanup = Task { await relaunched.stopLeftover() }
      while FileManager.default.fileExists(atPath: pidFile.path) { await Task.yield() }
      try await relaunched.start()
      await cleanup.value
      #expect(kill(pid, 0) != 0)
      #expect(try await answer(program, port, "GET", "slice") == "kept")
    } catch {
      Issue.record(error)
    }
    for started in [service, second, relaunched] { await started.stop(killAfter: .seconds(2)) }
    #expect(await relaunched.state == .stopped)
    let saved = locations.service("valkey-9").appending(path: "data/dump.rdb")
    #expect(FileManager.default.fileExists(atPath: saved.path))
    try? FileManager.default.removeItem(at: root)
  }

  @Test(arguments: ServiceKind.all.indices)
  func everyInstalledKindStartsListensOnThisMacOnlyAndStops(_ index: Int) async throws {
    let kind = ServiceKind.all[index]
    guard kind.category != .store, let program = builtPrograms?.installed(kind.id) else { return }
    let port = 16393 + index
    let extra = kind.options.flatMap { $0.choices.last?.arguments ?? [] }
    #expect(kind.options.isEmpty == extra.isEmpty)
    let service = ServiceProcess(
      kind.command(program, port: port, in: Locations(root: root), extra: extra))
    try await service.start()
    let pid = try #require(await pid(of: service))
    var listeners = ""
    for _ in 0..<150 where !listeners.contains("[::1]:\(port)") {
      try await Task.sleep(for: .milliseconds(100))
      listeners = try run("/usr/sbin/lsof", "-nP", "-a", "-p", "\(pid)", "-iTCP", "-sTCP:LISTEN")
    }
    #expect(listeners.contains("127.0.0.1:\(port)"))
    #expect(listeners.contains("[::1]:\(port)"))
    #expect(!listeners.contains("*:"))
    for _ in 0..<50 where await service.state != .running(pid: pid) {
      try await Task.sleep(for: .milliseconds(100))
    }
    #expect(await service.state == .running(pid: pid))
    await service.stop(killAfter: .seconds(20))
    #expect(await service.state == .stopped)
    #expect(kill(pid, 0) != 0)
    try? FileManager.default.removeItem(at: root)
  }

  @Test(arguments: [
    ("meilisearch", 16712, "/health", "available"), ("typesense", 16714, "/health", "true"),
    ("mongodb", 16716, "", "1"), ("rustfs", 16718, "/health/ready", "ok"),
  ])
  func aStoreStartsAnswersOnThisMacOnlyAndStops(
    _ id: String, port: Int, path: String, answer: String
  ) async throws {
    guard let kind = ServiceKind.all.first(where: { $0.id == id }),
      let program = builtPrograms?.installed(id)
    else { return }
    let service = ServiceProcess(kind.command(program, port: port, in: Locations(root: root)))
    try await service.start()
    let pid = try #require(await pid(of: service))
    let ask =
      path.isEmpty
      ? (
        program.directory.appending(path: "bin/mongosh").path,
        ["--quiet", "mongodb://127.0.0.1:\(port)", "--eval", "db.runCommand({ping: 1}).ok"]
      ) : ("/usr/bin/curl", ["-fsS", "-m", "5", "-w", "ok", "http://127.0.0.1:\(port)\(path)"])
    var body: String?
    if id == "typesense" {
      for _ in 0..<300 where await service.state != .running(pid: pid) {
        try await Task.sleep(for: .milliseconds(100))
      }
      body = try? Tool.run(ask.0, ask.1, environment: ["HOME": root.path])
      #expect(body?.contains(answer) == true, "Running before its health page answers")
    }
    for _ in 0..<300 where body == nil {
      try await Task.sleep(for: .milliseconds(100))
      body = try? Tool.run(ask.0, ask.1, environment: ["HOME": root.path])
    }
    #expect(body?.contains(answer) == true)
    let listeners = try run("/usr/sbin/lsof", "-nP", "-a", "-p", "\(pid)", "-iTCP", "-sTCP:LISTEN")
    #expect(listeners.contains("127.0.0.1:\(port)"))
    #expect(!listeners.contains("*:"))
    for _ in 0..<20 where await service.state != .running(pid: pid) {
      try await Task.sleep(for: .milliseconds(100))
    }
    #expect(await service.state == .running(pid: pid))
    await service.stop(killAfter: .seconds(30))
    #expect(await service.state == .stopped)
    #expect(kill(pid, 0) != 0)
    try? FileManager.default.removeItem(at: root)
  }

  @Test(arguments: ["postgresql", "mysql", "mariadb"])
  func aDatabaseAnswersQueriesAndKeepsItsDataAcrossARestart(_ id: String) async throws {
    guard let kind = ServiceKind.all.first(where: { $0.id == id }), let builtPrograms,
      let index = ServiceKind.all.firstIndex(of: kind)
    else { return }
    for program in kind.installed(in: builtPrograms) {
      await answersQueriesAndKeepsData(kind, program, port: 16403 + index)
    }
    try? FileManager.default.removeItem(at: root)
  }

  func answersQueriesAndKeepsData(
    _ kind: ServiceKind, _ program: InstalledProgram, port: Int
  ) async {
    let id = kind.id
    let client: (String) -> [String] =
      id == "postgresql"
      ? { ["-h", "127.0.0.1", "-p", "\(port)", "-U", "postgres", "-Atc", $0] }
      : { ["--no-defaults", "-h", "127.0.0.1", "-P", "\(port)", "-u", "root", "-N", "-e", $0] }
    let tool = program.directory.appending(path: "bin/\(id == "postgresql" ? "psql" : id)").path
    let extra = kind.options.flatMap { $0.choices.last?.arguments ?? [] }
    #expect(kind.options.isEmpty == extra.isEmpty)
    let command = kind.command(program, port: port, in: Locations(root: root), extra: extra)
    let service = ServiceProcess(command)
    do {
      try await service.start()
      try await waitUntilRunning(service)
      if id == "mariadb" {
        #expect(try Tool.run(tool, client("SHOW STATUS LIKE 'Ssl_cipher'")).contains("TLS"))
        let key = command.arguments.first { $0.hasPrefix("--ssl-key=") }?.dropFirst(10) ?? ""
        let rights = try FileManager.default.attributesOfItem(atPath: String(key))
        #expect(rights[.posixPermissions] as? Int == 0o600)
        _ = try Tool.run(tool, client("INSTALL SONAME 'auth_ed25519'"))
        _ = try Tool.run(
          tool, client("CREATE USER signer@'%' IDENTIFIED VIA ed25519 USING PASSWORD('pass')"))
        let launcher = try #require(
          Launchers.tools(of: ClientTarget(kind: kind, program: program, port: port)).first)
        let answer = try Tool.run(
          "/bin/sh",
          ["-c", launcher.1, "sh", "--user=signer", "--password=pass", "-N", "-e", "SELECT 41 + 1"]
        )
        #expect(answer.contains("42"))
      }
      _ = try Tool.run(tool, client("CREATE DATABASE shop"))
      try await service.start()
      await service.stop(killAfter: .seconds(30))
      #expect(await service.state == .stopped)
      try await service.start()
      try await waitUntilRunning(service)
      let databases = try Tool.run(
        tool,
        client(
          id == "postgresql"
            ? "SELECT datname FROM pg_database WHERE datname = 'shop'"
            : "SHOW DATABASES LIKE 'shop'"
        ))
      #expect(databases.contains("shop"))
    } catch {
      Issue.record(error)
    }
    await service.stop(killAfter: .seconds(30))
    #expect(await service.state == .stopped)
  }

  func waitUntilRunning(_ service: ServiceProcess) async throws {
    for _ in 0..<300 {
      if case .running = await service.state { return }
      try await Task.sleep(for: .milliseconds(100))
    }
    Issue.record("not running after 30 s")
  }

  func run(_ executable: String, _ arguments: String...) throws -> String {
    let process = Process()
    let output = Pipe()
    process.executableURL = URL(filePath: executable)
    process.arguments = arguments
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    try process.run()
    process.waitUntilExit()
    return String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
  }

  func pid(of service: ServiceProcess) async -> Int32? {
    switch await service.state {
    case .starting(let pid), .running(let pid): pid
    default: nil
    }
  }

  func ask(_ program: InstalledProgram, _ port: Int, _ words: String...) throws -> String {
    try ask(program, port, words)
  }

  func answer(_ program: InstalledProgram, _ port: Int, _ words: String...) async throws -> String {
    for _ in 0..<50 {
      if let answer = try? ask(program, port, words), !answer.isEmpty { return answer }
      try await Task.sleep(for: .milliseconds(100))
    }
    return ""
  }

  func ask(_ program: InstalledProgram, _ port: Int, _ words: [String]) throws -> String {
    let client = Process()
    let output = Pipe()
    client.executableURL = program.directory.appending(path: "bin/valkey-cli")
    client.arguments = ["-p", "\(port)"] + words
    client.standardOutput = output
    client.standardError = FileHandle.nullDevice
    try client.run()
    client.waitUntilExit()
    let data = output.fileHandleForReading.readDataToEndOfFile()
    return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
  }
}
