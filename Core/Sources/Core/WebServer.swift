import Foundation

private struct RunningCommand {
  let signature: [String]
  let process: ServiceProcess
  let watch: Task<Void, Never>
}

public actor WebServer {
  public nonisolated let process: ServiceProcess
  public nonisolated let authority: CertificateAuthority
  public nonisolated let store: SiteStore

  private let program: InstalledProgram
  private let locations: Locations
  private let httpPort: Int
  private let httpsPort: Int
  private let authorityName: String
  private let phpBasePort: Int
  private let phpOptions: @Sendable () -> PHPOptions
  private let tools: @Sendable () -> [Site]
  private let network: @Sendable () -> [UInt8]?
  private let nginx: InstalledProgram?
  private let nginxPort: Int
  public nonisolated let nginxProcess: ServiceProcess?
  private var commands: [String: RunningCommand] = [:]
  private var startedSites: Set<String>?
  private var branchParents: [String: String] = [:]
  private var held: Set<String> = []
  private var isHeldChanged = false
  private let wakePort: Int?
  private let stoppedHint: String
  public nonisolated let commandChanges: AsyncStream<(id: String, state: ServiceState)>
  private let commandNews: AsyncStream<(id: String, state: ServiceState)>.Continuation
  private var runtimes: [String: (program: InstalledProgram, process: ServiceProcess)] = [:]
  private var wantedRuntimes: [String: InstalledProgram] = [:]
  private var runtimeRun: Task<SiteProblem?, Never>?
  private let beforeCommands: @Sendable () async -> Void
  private var isStarted = false
  private var lastChange: Task<Void, Error>?
  private var starting: Task<Void, Error>?
  private let announcer = NameAnnouncer()
  public nonisolated var announcements: AsyncStream<(name: String, state: Announcement)> {
    announcer.changes
  }

  private var instance: URL { locations.service("apache") }
  private var configFile: URL { instance.appending(path: "httpd.conf") }

  public init(
    program: InstalledProgram, locations: Locations, httpPort: Int, httpsPort: Int,
    authorityName: String, phpBasePort: Int = 9000,
    phpOptions: @escaping @Sendable () -> PHPOptions = { PHPOptions() },
    tools: @escaping @Sendable () -> [Site] = { [] },
    nginx: InstalledProgram? = nil, nginxPort: Int = 8480,
    network: @escaping @Sendable () -> [UInt8]? = { LocalNetwork.address() },
    beforeCommands: @escaping @Sendable () async -> Void = {},
    startedSites: Set<String>? = nil, wakePort: Int? = nil,
    stoppedHint: String = localized("Start this site in the app that serves it.")
  ) {
    self.startedSites = startedSites
    self.wakePort = wakePort
    self.stoppedHint = stoppedHint
    self.network = network
    self.beforeCommands = beforeCommands
    self.nginx = nginx
    self.nginxPort = nginxPort
    nginxProcess = nginx.map {
      ServiceProcess(Nginx.command($0, port: nginxPort, locations: locations))
    }
    (commandChanges, commandNews) = AsyncStream.makeStream()
    self.phpBasePort = phpBasePort
    self.phpOptions = phpOptions
    self.tools = tools
    self.program = program
    self.locations = locations
    self.httpPort = httpPort
    self.httpsPort = httpsPort
    self.authorityName = authorityName
    authority = CertificateAuthority(folder: locations.root.appending(path: "certs"))
    store = SiteStore(folder: locations.root.appending(path: "sites"))
    let instance = locations.service("apache")
    var command =
      ServiceCommand(
        executable: program.directory.appending(path: "bin/httpd"),
        arguments: [
          "-d", program.directory.path, "-f", instance.appending(path: "httpd.conf").path,
          "-DFOREGROUND",
        ],
        workingDirectory: instance,
        log: locations.logs.appending(path: "apache.log"),
        port: httpPort,
        pidFile: Self.pidFile(in: locations))
    command.revivesAfter = .seconds(5)
    process = ServiceProcess(command)
  }

  public static let deviceCertificatePath = Apache.authorityPath

  public static func pidFile(in locations: Locations) -> URL {
    locations.root.appending(path: "run/apache.pid")
  }

  public func start() async throws {
    if let starting { return try await starting.value }
    let task = Task { try await self.startNow() }
    starting = task
    defer { starting = nil }
    try await task.value
  }

  private func startNow() async throws {
    if isStarted, await process.state.isUp { return }
    isStarted = false
    try await apply()
    for (line, program) in PHP.lines(in: locations) where wantedRuntimes[line] == nil {
      await ServiceProcess(runtime(program, line)).stopLeftover()
    }
    isStarted = true
    let phpProblem: SiteProblem?
    do {
      await process.stopLeftover()
      if somethingListens(on: httpsPort) { throw ServiceError.portInUse(httpsPort) }
      phpProblem = await runRuntimes()
      try await process.start()
    } catch {
      await stopNow()
      throw error
    }
    if let phpProblem { throw phpProblem }
  }

  // note: a stop that comes while the server starts waits for that start and for the changes
  // under way: what they bring up after it would stay without an owner.
  public func stop() async {
    _ = await starting?.result
    isStarted = false
    _ = await runtimeRun?.value
    await stopNow()
  }

  private func stopNow() async {
    isStarted = false
    await process.stop()
    for (_, running) in runtimes { await running.process.stop() }
    runtimes = [:]
    await nginxProcess?.stop()
    await runCommands(of: [])
  }

  // note: with no set given here or at init every site is served and its switched-on commands
  // run, as the engine did before a site could be started by itself; the app always
  // gives one.
  public func hold(_ names: Set<String>) {
    (isHeldChanged, held) = (isHeldChanged || names != held, names)
  }

  public func start(onlySitesNamed names: Set<String>) async {
    let isChanged = names != startedSites || isHeldChanged
    isHeldChanged = false
    startedSites = names
    guard isStarted else { return }
    if isChanged { try? await apply() } else { _ = await runRuntimes() }
  }

  public func startNginx() async throws {
    try await apply()
    try await nginxProcess?.start()
  }

  public func stopNginx() async {
    await nginxProcess?.stop()
  }

  public func retire() async {
    await stop()
    for name in await announcer.names { await announcer.withdraw(name) }
  }

  public func save(_ site: Site) async throws {
    if let line = site.php, PHP.lines(in: locations)[line] == nil {
      throw SiteProblem(message: localized("PHP \(line) is not installed."))
    }
    if site.usesNginx {
      guard nginx != nil else {
        throw SiteProblem(message: localized("nginx is not installed."))
      }
      if site.rules != nil, site.problem == nil {
        try testNginx(with: served.filter { $0.name != site.name } + [site])
      }
    }
    if let refusal = refusal(of: site) { throw SiteProblem(message: refusal) }
    try store.save(site)
    try await apply()
  }

  // note: a worktree's address counts only while it answers there: a site that had the address
  // before the worktree came keeps it.
  public func refusal(of site: Site, isTool: Bool = false) -> String? {
    let others = tools().filter { !isTool || $0.name != site.name }
    let kept = Set(
      Site.keptNames.map { "\($0).local" } + [Apache.fallbackName] + others.flatMap(\.names)
    ).subtracting(isTool ? [site.address] : [])
    if let name = site.names.first(where: kept.contains) {
      return localized("\(name) is kept for the app's own tools.")
    }
    let stored = store.all()
    let taken = Set(stored.filter { isTool || $0.name != site.name }.flatMap(\.names))
    if let name = site.names.first(where: taken.contains) {
      return localized("\(name) already opens another site.")
    }
    let ofBranches = Set(branches(of: stored).flatMap(\.site.names))
    return site.names.first(where: ofBranches.contains).map {
      localized("\($0) already opens something else.")
    }
  }

  private func runtime(_ program: InstalledProgram, _ line: String) -> ServiceCommand {
    PHP.command(
      program, line: line, port: PHP.port(of: line, base: phpBasePort), locations: locations)
  }

  // note: a php-fpm that stops by itself is started again only by the next change to the
  // sites or the next start of the web server; showing it as its own row comes later.
  private func runRuntimes() async -> SiteProblem? {
    let earlier = runtimeRun
    let run = Task {
      _ = await earlier?.value
      return await runRuntimesInTurn()
    }
    runtimeRun = run
    return await run.value
  }

  private func runRuntimesInTurn() async -> SiteProblem? {
    guard isStarted else { return nil }
    var problem: SiteProblem?
    for (line, running) in runtimes {
      if wantedRuntimes[line] == running.program, await running.process.state.isUp { continue }
      await running.process.stop()
      runtimes[line] = nil
    }
    for (line, program) in wantedRuntimes where runtimes[line] == nil {
      let process = ServiceProcess(runtime(program, line))
      do {
        try await process.start()
      } catch {
        problem =
          problem
          ?? SiteProblem(
            message: localized("PHP \(line) did not start: \(error.localizedDescription)."))
        continue
      }
      runtimes[line] = (program, process)
      for _ in 0..<100 {
        guard case .starting = await process.state else { break }
        try? await Task.sleep(for: .milliseconds(100))
      }
      guard case .running = await process.state else {
        problem =
          problem
          ?? SiteProblem(
            message: localized("PHP \(line) did not start; see php-\(line)-fpm.log in Logs."))
        continue
      }
    }
    if let nginxProcess, served.contains(where: \.usesNginx), await !nginxProcess.state.isUp {
      do {
        try await nginxProcess.start()
      } catch {
        problem =
          problem
          ?? SiteProblem(
            message: localized("nginx did not start: \(error.localizedDescription)."))
      }
    }
    await runCommands(of: served)
    return problem
  }

  public static func commandID(_ site: Site, _ command: SiteCommand) -> String {
    "\(site.name)-\(command.slug)"
  }

  public nonisolated func commandEnvironment(of site: Site) -> [String: String] {
    var environment = ProcessInfo.processInfo.environment.filter {
      ["HOME", "USER", "LOGNAME", "TMPDIR", "LANG", "SHELL"].contains($0.key)
    }
    environment["PATH"] = Launchers.path(in: locations)
    environment["LANG"] = environment["LANG"] ?? "en_US.UTF-8"
    environment["SSL_CERT_FILE"] = authority.writeRoots()?.path
    environment.merge(site.environment ?? [:]) { $1 }
    return environment
  }

  // note: what a site's commands were started with, so that they start again when it changes;
  // recording a site's requests changes nothing for them.
  private func phpSettings(of lines: Set<String>) -> [String: String] {
    var options = phpOptions()
    options.traceFolder = nil
    let programs = PHP.lines(in: locations).filter { lines.contains($0.key) }
    return Dictionary(
      uniqueKeysWithValues: programs.map { line, program in
        (
          line,
          line + PHP.settings(program, line: line, locations: locations, options: options)
        )
      })
  }

  // note: a command that stops by itself is started again as a server is (ServiceProcess);
  // after the third time in ten minutes, the next change to the sites starts it.
  private func runCommands(of sites: [Site]) async {
    await beforeCommands()
    var wanted: [String: ServiceCommand] = [:]
    var lines: [String: String] = [:]
    let settings = phpSettings(of: Set(sites.compactMap(\.php)))
    for site in sites where startedSites?.contains(site.name) != false {
      for command in site.commands ?? [] where command.isOn {
        let environment = commandEnvironment(of: site)
        let id = WebServer.commandID(site, command)
        var run = ServiceCommand(
          executable: URL(filePath: "/bin/sh"), arguments: ["-c", "exec \(command.command)"],
          environment: environment, workingDirectory: site.folder,
          log: locations.logs.appending(path: "\(id).log"),
          pidFile: locations.root.appending(path: "run/command-\(id).pid"))
        run.leftoverByStartTime = true
        run.revivesAfter = .seconds(5)
        run.revivesCleanExit = true
        run.stopsGroup = true
        wanted[id] = run
        lines[id] = site.php.map { settings[$0] ?? $0 }
      }
    }
    let signature = { (id: String, run: ServiceCommand) in
      run.arguments + [run.workingDirectory?.path ?? "", lines[id] ?? ""]
        + run.environment.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
    }
    for (id, running) in commands {
      if let run = wanted[id], signature(id, run) == running.signature,
        await running.process.state.isUp
      {
        continue
      }
      await running.process.stop()
      running.watch.cancel()
      commands[id] = nil
      commandNews.yield((id, .stopped))
    }
    for (id, run) in wanted where commands[id] == nil {
      let process = ServiceProcess(run)
      let watch = Task { [commandNews] in
        for await state in process.states { commandNews.yield((id, state)) }
      }
      commands[id] = RunningCommand(signature: signature(id, run), process: process, watch: watch)
      do {
        try await process.start()
      } catch {
        commandNews.yield((id, .exited(status: -1)))
      }
    }
  }

  public func restartCommands() async {
    for (id, running) in commands {
      await running.process.stop()
      running.watch.cancel()
      commandNews.yield((id, .stopped))
    }
    commands = [:]
    try? await apply()
  }

  public func remove(_ name: String) async throws {
    let site = store.all().first { $0.name == name }
    try store.remove(name)
    try await apply()
    let logs =
      ["error", "access"].map { "site-\(name)-\($0)" }
      + (site.map { site in (site.commands ?? []).map { Self.commandID(site, $0) } } ?? [])
    for log in logs {
      try? FileManager.default.removeItem(at: locations.logs.appending(path: "\(log).log"))
    }
  }

  public func apply() async throws {
    let earlier = lastChange
    let change = Task {
      _ = await earlier?.result
      let phpProblem = try await self.write()
      try await self.reload()
      if let phpProblem { throw phpProblem }
    }
    lastChange = change
    try await change.value
  }

  private func reload() async throws {
    for _ in 0..<100 {
      guard case .starting = await process.state else { break }
      try await Task.sleep(for: .milliseconds(100))
    }
    guard case .running = await process.state else { return }
    let ownPidFile = instance.appending(path: "httpd-own.pid").path
    let lastLoad = {
      (try? FileManager.default.attributesOfItem(atPath: ownPidFile))?[.modificationDate] as? Date
    }
    let before = lastLoad()
    await process.signal(SIGUSR1)
    for _ in 0..<100 where lastLoad() == before {
      guard await process.state.isUp else {
        throw SiteProblem(message: localized("Apache stopped; see apache-error.log in Logs."))
      }
      try await Task.sleep(for: .milliseconds(50))
    }
  }

  private var served: [Site] {
    let stored = store.all().filter { $0.problem == nil }
    let branches = branches(of: stored)
    branchParents = Dictionary(uniqueKeysWithValues: branches.map { ($0.site.name, $0.parent) })
    let sites = stored + branches.map(\.site)
    let taken = Set(sites.flatMap(\.names))
    return sites + tools().filter { taken.isDisjoint(with: $0.names) && $0.problem == nil }
  }

  private func branches(of stored: [Site]) -> [(site: Site, parent: String)] {
    var taken = Set(stored.flatMap(\.names))
    var found: [(site: Site, parent: String)] = []
    for site in stored {
      for branch in Worktrees.sites(of: site, taken: taken) {
        taken.formUnion(branch.names)
        found.append((branch, site.name))
      }
    }
    return found
  }

  public func networkChanged() async {
    if await !announcer.names.isEmpty { try? await announce() }
  }

  private func announce() async throws {
    let network = network()
    let wanted = Dictionary(
      served.flatMap { site in site.names.map { ($0, site.isShared ? network : nil) } },
      uniquingKeysWith: { first, _ in first })
    for name in await announcer.names.subtracting(wanted.keys) { await announcer.withdraw(name) }
    for (name, address) in wanted { try await announcer.announce(name, at: address) }
  }

  private var nginxInstance: URL { locations.service("nginx") }

  private var phpPorts: [String: Int] {
    wantedRuntimes.mapValues { PHP.port(of: PHP.line(of: $0), base: phpBasePort) }
  }

  private func nginxConfig(for sites: [Site]) -> String {
    Nginx.config(
      sites: sites, program: nginx?.directory ?? locations.programs, instance: nginxInstance,
      logs: locations.logs, port: nginxPort, httpPort: httpPort, httpsPort: httpsPort,
      phpPorts: phpPorts.merging(
        PHP.lines(in: locations).map { ($0.key, PHP.port(of: $0.key, base: phpBasePort)) }
      ) { first, _ in first }, uploadMegabytes: phpOptions().uploadMegabytes)
  }

  private func testNginx(_ candidate: URL, _ nginx: InstalledProgram) throws {
    do {
      try Tool.run(
        nginx.directory.appending(path: "sbin/nginx").path,
        Nginx.arguments(config: candidate, locations: locations) + ["-t", "-q"])
    } catch let failure as ToolFailure {
      let said = failure.output.trimmingCharacters(in: .whitespacesAndNewlines)
      throw SiteProblem(message: localized("nginx does not accept its settings: \(said)"))
    }
  }

  private func testNginx(with sites: [Site]) throws {
    guard let nginx else { return }
    let files = FileManager.default
    try files.createDirectory(
      at: nginxInstance.appending(path: "tmp"), withIntermediateDirectories: true)
    try files.createDirectory(at: locations.logs, withIntermediateDirectories: true)
    let candidate = nginxInstance.appending(path: "nginx.conf.try")
    defer { try? files.removeItem(at: candidate) }
    try nginxConfig(for: sites).write(to: candidate, atomically: true, encoding: .utf8)
    try testNginx(candidate, nginx)
  }

  public func renewCertificates() async throws {
    let names = served.map(\.names) + [[Apache.fallbackName]]
    if isStarted, !names.allSatisfy(authority.isIssued) { try await apply() }
  }

  private func write() async throws -> SiteProblem? {
    let sites = served
    try authority.create(named: authorityName)
    var certificates: [String: SiteCertificate] = [:]
    for site in sites { certificates[site.name] = try authority.issue(for: site.names) }

    let files = FileManager.default
    for folder in [instance.appending(path: "run"), locations.logs] {
      try files.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    let installed = PHP.lines(in: locations)
    wantedRuntimes = [:]
    for line in Set(sites.compactMap(\.php)) { wantedRuntimes[line] = installed[line] }
    var changed: Set<String> = []
    for (line, program) in wantedRuntimes {
      let port = PHP.port(of: line, base: phpBasePort)
      if try PHP.write(
        program, line: line, port: port, locations: locations, options: phpOptions())
      {
        changed.insert(line)
      }
    }
    let nginxFile = nginxInstance.appending(path: "nginx.conf")
    let nginxText = nginxConfig(for: sites)
    if let nginx, (try? String(contentsOf: nginxFile, encoding: .utf8)) != nginxText {
      try files.createDirectory(
        at: nginxInstance.appending(path: "tmp"), withIntermediateDirectories: true)
      let candidate = nginxFile.appendingPathExtension("new")
      try nginxText.write(to: candidate, atomically: true, encoding: .utf8)
      try testNginx(candidate, nginx)
      _ = try files.replaceItemAt(nginxFile, withItemAt: candidate)
      await nginxProcess?.signal(SIGHUP)
    }
    var deviceCertificate: URL?
    if sites.contains(where: \.isShared) {
      let offered = instance.appending(path: "device/authority.crt")
      try files.createDirectory(
        at: offered.deletingLastPathComponent(), withIntermediateDirectories: true)
      let made = try authority.certificateForDevices(named: authorityName)
      if !files.contentsEqual(atPath: made.path, andPath: offered.path) {
        try? files.removeItem(at: offered)
        try files.copyItem(at: made, to: offered)
      }
      deviceCertificate = offered
    }
    let asleep = Set(
      store.all().filter { $0.sleeps == true && !held.contains($0.name) }.map(\.name))
    let sleeping = asleep.union(branchParents.filter { asleep.contains($0.value) }.keys)
    let config = Apache.config(
      sites: sites, certificates: certificates,
      fallback: try authority.issue(for: [Apache.fallbackName]), instance: instance,
      logs: locations.logs,
      httpPort: httpPort, httpsPort: httpsPort,
      phpPorts: phpPorts, nginxPort: nginx == nil ? nil : nginxPort,
      uploadMegabytes: phpOptions().uploadMegabytes,
      stopped: startedSites.map { started in
        Set(store.all().map(\.name)).subtracting(started)
          .union(branchParents.filter { !started.contains($0.value) }.keys)
      } ?? [],
      stoppedHint: stoppedHint, deviceCertificate: deviceCertificate,
      sleeping: sleeping, wakePort: wakePort, traced: phpOptions().tracedSites ?? [])
    let candidate = configFile.appendingPathExtension("new")
    try config.write(to: candidate, atomically: true, encoding: .utf8)
    try Tool.run(
      program.directory.appending(path: "bin/httpd").path,
      ["-d", program.directory.path, "-f", candidate.path, "-t"])
    _ = try files.replaceItemAt(configFile, withItemAt: candidate)

    try await announce()
    for line in changed { await runtimes[line]?.process.signal(SIGUSR2) }
    return isStarted ? await runRuntimes() : nil
  }
}
