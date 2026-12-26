import Foundation

public enum ServiceState: Equatable, Sendable {
  case stopped
  case starting(pid: Int32)
  case running(pid: Int32)
  case exited(status: Int32)

  public var isUp: Bool {
    switch self {
    case .starting, .running: true
    case .stopped, .exited: false
    }
  }
}

public enum ServiceError: LocalizedError, Equatable {
  case portInUse(Int)
  case dataIsNewer(data: String, program: String)

  public var errorDescription: String? {
    switch self {
    case .portInUse(let port): localized("port \(String(port)) is in use")
    case .dataIsNewer(let data, let program):
      localized(
        """
        its data was written by version \(data), which is newer than this program (\(program)); \
        install version \(data) or newer
        """)
    }
  }
}

public struct ServiceSetup: Sendable {
  public var marker: URL
  public var executable: URL
  public var arguments: [String]

  public init(marker: URL, executable: URL, arguments: [String]) {
    self.marker = marker
    self.executable = executable
    self.arguments = arguments
  }
}

public struct ServiceCommand: Sendable {
  public var executable: URL
  public var arguments: [String]
  public var environment: [String: String]
  public var workingDirectory: URL?
  public var log: URL
  public var port: Int?
  public var pidFile: URL?
  public var temporaryFolder: URL?
  public var stopSignal: Int32
  public var setup: ServiceSetup?
  public var leftoverByStartTime = false
  public var revivesAfter: Duration?
  public var revivesCleanExit = false
  public var sparesCleanExitAfter = Duration.seconds(60)
  public var stopsGroup = false
  public var otherPorts: [Int] = []
  public var startArguments: (@Sendable () throws -> [String])?
  public var isReady: (@Sendable () async -> Bool)?
  public func argumentsNow() throws -> [String] { try arguments + (startArguments?() ?? []) }

  public init(
    executable: URL,
    arguments: [String] = [],
    environment: [String: String] = [:],
    workingDirectory: URL? = nil,
    log: URL,
    port: Int? = nil,
    pidFile: URL? = nil,
    stopSignal: Int32 = SIGTERM,
    setup: ServiceSetup? = nil
  ) {
    self.executable = executable
    self.arguments = arguments
    self.environment = environment
    self.workingDirectory = workingDirectory
    self.log = log
    self.port = port
    self.pidFile = pidFile
    self.stopSignal = stopSignal
    self.setup = setup
  }
}

public actor ServiceProcess {
  public private(set) var state: ServiceState = .stopped {
    didSet { if state != oldValue { changes.yield(state) } }
  }
  public nonisolated let states: AsyncStream<ServiceState>

  private let command: ServiceCommand
  private let changes: AsyncStream<ServiceState>.Continuation
  private var process: Process?
  private var stopping = false
  private var starting = false
  private var readiness: Task<Void, Never>?
  private var exitWaiters: [CheckedContinuation<Void, Never>] = []
  private var leftoverCleanup: Task<Void, Never>?
  private var started = ContinuousClock.now
  private var revivals: [ContinuousClock.Instant] = []
  private var revival: Task<Void, Never>?
  private var awaitsRevival = false

  public init(_ command: ServiceCommand) {
    self.command = command
    (states, changes) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
  }

  public func start() async throws {
    guard process == nil, !starting else { return }
    starting = true
    defer { starting = false }
    await stopLeftover()
    for port in [command.port].compactMap(\.self) + command.otherPorts
    where somethingListens(on: port) {
      throw ServiceError.portInUse(port)
    }
    let files = FileManager.default
    let folders = [
      command.log.deletingLastPathComponent(), command.workingDirectory,
      command.pidFile?.deletingLastPathComponent(), command.temporaryFolder,
    ]
    for folder in folders {
      if let folder { try files.createDirectory(at: folder, withIntermediateDirectories: true) }
    }
    if !files.fileExists(atPath: command.log.path) {
      files.createFile(atPath: command.log.path, contents: nil)
    }
    if let setup = command.setup, !files.fileExists(atPath: setup.marker.path) {
      try await Task.detached {
        try Tool.run(setup.executable.path, setup.arguments)
      }.value
    }
    let descriptor = open(command.log.path, O_WRONLY | O_APPEND)
    guard descriptor >= 0 else { throw CocoaError(.fileWriteNoPermission) }
    let log = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)

    let process = Process()
    process.executableURL = command.executable
    process.arguments = try command.argumentsNow()
    process.environment = command.environment
    process.currentDirectoryURL = command.workingDirectory
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = log
    process.standardError = log
    process.terminationHandler = { [weak self] finished in
      let status = finished.terminationStatus
      Task { await self?.exited(status) }
    }
    try process.run()
    self.process = process
    started = .now
    if let pidFile = command.pidFile {
      let pid = process.processIdentifier
      let mark = command.leftoverByStartTime ? " \(startTime(of: pid) ?? 0)" : ""
      try? "\(pid)\(mark)".write(to: pidFile, atomically: true, encoding: .utf8)
    }
    let pid = process.processIdentifier
    guard let port = command.port else {
      state = .running(pid: pid)
      return
    }
    state = .starting(pid: pid)
    readiness = Task { [weak self, command] in
      while !Task.isCancelled {
        if somethingListens(on: port), await command.isReady?() ?? true {
          await self?.answered(pid)
          return
        }
        try? await Task.sleep(for: .milliseconds(100))
      }
    }
  }

  private func answered(_ pid: Int32) {
    if state == .starting(pid: pid) { state = .running(pid: pid) }
  }

  public func signal(_ signal: Int32) {
    if let process, process.isRunning, !stopping { kill(process.processIdentifier, signal) }
  }

  public func stopLeftover(killAfter: Duration = .seconds(10)) async {
    if let leftoverCleanup { return await leftoverCleanup.value }
    guard process == nil, let pidFile = command.pidFile,
      let record = try? String(contentsOf: pidFile, encoding: .utf8).split(separator: " "),
      let pid = record.first.flatMap({ Int32($0) })
    else { return }
    try? FileManager.default.removeItem(at: pidFile)
    if command.leftoverByStartTime {
      guard let started = startTime(of: pid), started > 0, record.count == 2,
        record[1] == "\(started)"
      else {
        return
      }
    } else {
      guard let ours = realpath(command.executable.path, nil) else { return }
      defer { free(ours) }
      guard executablePath(of: pid) == String(cString: ours) else { return }
    }
    let target = command.stopsGroup && getpgid(pid) == pid ? -pid : pid
    kill(target, command.stopSignal)
    let cleanup = Task {
      let asked = ContinuousClock.now
      while kill(pid, 0) == 0 {
        if ContinuousClock.now - asked > killAfter {
          for child in children(of: pid) { kill(child, SIGKILL) }
          kill(target, SIGKILL)
        }
        try? await Task.sleep(for: .milliseconds(50))
      }
    }
    leftoverCleanup = cleanup
    await cleanup.value
    leftoverCleanup = nil
  }

  public func stop(killAfter: Duration = .seconds(10)) async {
    revival?.cancel()
    guard let process else {
      if awaitsRevival, state.isUp { state = .stopped }
      awaitsRevival = false
      return
    }
    stopping = true
    let pid = process.processIdentifier
    let stopSignal = command.stopSignal
    let below = children(of: pid).map { ($0, startTime(of: $0)) }
    // note: a site's command is a tree (npm, a watcher, the program the watcher built), and
    // a watcher may put what it starts into a group of its own. The whole group of the
    // command is asked to stop, so each watcher ends what it started.
    let target = command.stopsGroup && getpgid(pid) == pid ? -pid : pid
    if process.isRunning { kill(target, stopSignal) }
    let killer = Task {
      let asked = ContinuousClock.now
      while ContinuousClock.now - asked < killAfter {
        try await Task.sleep(for: min(.seconds(1), killAfter))
        kill(pid, stopSignal)
      }
      for child in children(of: pid) { kill(child, SIGKILL) }
      kill(target, SIGKILL)
    }
    await withCheckedContinuation { exitWaiters.append($0) }
    killer.cancel()
    let left = ContinuousClock.now
    while target != pid, kill(target, 0) == 0, ContinuousClock.now - left < .seconds(5) {
      try? await Task.sleep(for: .milliseconds(50))
    }
    if target != pid, kill(target, 0) == 0 { kill(target, SIGKILL) }
    for (child, started) in below where started != nil && startTime(of: child) == started {
      kill(child, SIGTERM)
    }
  }

  private func exited(_ status: Int32) {
    let ended = process?.processIdentifier ?? 0
    process = nil
    readiness?.cancel()
    if let pidFile = command.pidFile { try? FileManager.default.removeItem(at: pidFile) }
    let comesAgain = !stopping && revive(status)
    state =
      stopping
      ? .stopped : comesAgain && status == 0 ? .starting(pid: ended) : .exited(status: status)
    stopping = false
    for waiter in exitWaiters { waiter.resume() }
    exitWaiters = []
  }

  // note: a server that ran for a while and then died is started again after two seconds, at
  // most three times in ten minutes; after that it stays stopped. Its log says what happened.
  // One that ended by itself without an error (asked to by its own client) stays stopped,
  // unless it is a command that ends so to be started again (revivesCleanExit); such an end
  // after a minute's run is an asked one (`queue:restart`) and does not count toward the three.
  private func revive(_ status: Int32) -> Bool {
    let now = ContinuousClock.now
    revivals.removeAll { now - $0 > .seconds(600) }
    guard status != 0 || command.revivesCleanExit, let least = command.revivesAfter,
      now - started >= least
    else { return false }
    let what = status == 0 ? "Ended by itself" : "Stopped unexpectedly"
    let counts = status != 0 || now - started < command.sparesCleanExitAfter
    guard !counts || revivals.count < 3 else {
      record("\(what) (status \(status)) for the fourth time in ten minutes.")
      return false
    }
    if counts { revivals.append(now) }
    record("\(what) (status \(status)). Starting it again.")
    awaitsRevival = true
    revival = Task { [weak self] in
      try? await Task.sleep(for: .seconds(2))
      if !Task.isCancelled { await self?.startAgain(after: status) }
    }
    return true
  }

  private func startAgain(after status: Int32) async {
    guard awaitsRevival else { return }
    awaitsRevival = false
    do { try await start() } catch { state = .exited(status: status) }
  }

  private func record(_ text: String) {
    guard let log = try? FileHandle(forWritingTo: command.log) else { return }
    defer { try? log.close() }
    _ = try? log.seekToEnd()
    try? log.write(contentsOf: Data("\(Date.now.formatted(.iso8601)) [notice] \(text)\n".utf8))
  }
}

private func children(of pid: Int32) -> [Int32] {
  var found = [Int32](repeating: 0, count: 1024)
  _ = proc_listchildpids(pid, &found, Int32(found.count * MemoryLayout<Int32>.size))
  return found.filter { $0 > 0 }
}

private func startTime(of pid: Int32) -> UInt64? {
  var info = proc_bsdinfo()
  let size = Int32(MemoryLayout<proc_bsdinfo>.size)
  guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
  return info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec
}

private func executablePath(of pid: Int32) -> String? {
  var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
  guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
  return String(cString: buffer)
}

// note: sees a listener on 127.0.0.1, on ::1 and on all addresses.
public func somethingListens(on port: Int) -> Bool {
  answers(port) || answersOverIPv6(port)
}

private func answersOverIPv6(_ port: Int) -> Bool {
  let descriptor = socket(AF_INET6, SOCK_STREAM, 0)
  defer { close(descriptor) }
  var address = sockaddr_in6()
  address.sin6_family = sa_family_t(AF_INET6)
  address.sin6_port = in_port_t(port).bigEndian
  address.sin6_addr = in6addr_loopback
  return withUnsafePointer(to: &address) {
    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
      connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in6>.size)) == 0
    }
  }
}

private func answers(_ port: Int) -> Bool {
  let descriptor = socket(AF_INET, SOCK_STREAM, 0)
  defer { close(descriptor) }
  var address = sockaddr_in()
  address.sin_family = sa_family_t(AF_INET)
  address.sin_port = in_port_t(port).bigEndian
  address.sin_addr.s_addr = inet_addr("127.0.0.1")
  return withUnsafePointer(to: &address) {
    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
      connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
    }
  }
}
