import Core
import Foundation
import Observation

@MainActor @Observable final class ServiceModel: Identifiable {
  let kind: ServiceKind
  let program: InstalledProgram
  let id: String
  let title: String
  let version: String
  var fullTitle: String { "\(kind.name) \(version)" }
  let port: Int
  private(set) var state = ServiceState.stopped
  private(set) var startFailure: String?
  private(set) var revived: Date?
  private(set) var takenPort: Int?
  private(set) var isChanging = false
  var startedFor: Set<String> = []
  private(set) var databases: [String] = []
  private(set) var databaseFailure: String?
  private(set) var isWorkingOnDatabases = false
  let database: Database?
  var backupsFolder: (@Sendable (String) -> URL)?
  var movesToTrash: ((URL) throws -> Void)?
  private(set) var backups: [String: [Backup]] = [:]
  let log: URL
  var ownSettings: URL?
  var ownSettingsRead: Date?
  private let process: ServiceProcess
  private let startProcess: @Sendable () async throws -> Void
  private let stopProcess: @Sendable () async -> Void
  private var watcher: Task<Void, Never>?
  private var notice: Task<Void, Never>?
  private(set) var ranFor = Duration.zero
  private var upSince: ContinuousClock.Instant?
  var ranAWhile: Bool { ranFor >= Notice.aWhile }
  static var stayedStopped: ((ServiceModel) -> Void)?

  convenience init(
    kind: ServiceKind, program: InstalledProgram, port: Int, command: ServiceCommand
  ) {
    let process = ServiceProcess(command)
    self.init(
      kind: kind, program: program, port: port, process: process, log: command.log,
      start: { try await process.start() }, stop: { await process.stop() })
  }

  init(
    kind: ServiceKind, program: InstalledProgram, port: Int, process: ServiceProcess, log: URL,
    start: @escaping @Sendable () async throws -> Void,
    stop: @escaping @Sendable () async -> Void
  ) {
    self.kind = kind
    self.program = program
    id = kind.instance(program)
    database = Database(kind: kind, program: program, port: port)
    stopProcess = stop
    self.log = log
    title = kind.title(program)
    version = program.version
    self.port = port
    self.process = process
    startProcess = start
    watcher = Task { [weak self, process] in
      await process.stopLeftover()
      for await state in process.states {
        if case .exited = self?.state, state.isUp { self?.revived = .now }
        self?.become(state)
        if case .exited = state { self?.noticeUnlessStartedAgain() }
        if case .running = state { await self?.refreshDatabases() }
      }
    }
  }

  isolated deinit {
    watcher?.cancel()
    notice?.cancel()
  }

  // note: a server that stops by itself is started again two seconds later, at most three
  // times in ten minutes (ServiceProcess); one that is still stopped after four seconds is
  // reported once.
  private func noticeUnlessStartedAgain() {
    notice?.cancel()
    notice = Task { [weak self] in
      try? await Task.sleep(for: .seconds(4))
      guard let self, !Task.isCancelled, case .exited = self.state else { return }
      Self.stayedStopped?(self)
    }
  }

  var startsAtOpenKey: String { "\(id.replacing(".", with: "_"))StartsAtOpen" }

  var portKey: String { ServiceKind.portKey(of: id) }

  var connectionURL: String? { kind.connectionURL(port: port) }

  var stateSymbol: String {
    if needsAttention { return "diamond.fill" }
    return switch state {
    case .starting: "circle.dotted"
    case .running: "circle.fill"
    case .stopped, .exited: "circle"
    }
  }

  var isRunning: Bool {
    switch state {
    case .starting, .running: true
    case .stopped, .exited: false
    }
  }

  var needsAttention: Bool {
    if case .exited = state { true } else { startFailure != nil }
  }

  var status: String {
    if let startFailure {
      return isRunning
        ? localized("Running on port \(String(port)); \(startFailure)")
        : localized("Stopped: \(startFailure)")
    }
    return switch state {
    case .starting: localized("Starting…")
    case .running: localized("Running on port \(String(port))")
    case .stopped: localized("Stopped")
    case .exited: localized("Stopped unexpectedly")
    }
  }

  var pageStatus: String {
    (isRunning ? revived : nil).map {
      localized(
        """
        \(status). Started again at \($0.formatted(date: .omitted, time: .shortened)) \
        after it stopped unexpectedly
        """)
    } ?? status
  }

  func toggle() async {
    guard !isChanging else { return }
    isChanging = true
    defer { isChanging = false }
    (revived, startedFor, ranFor) = (nil, [], .zero)
    if isRunning {
      await stopProcess()
      (startFailure, takenPort) = (nil, nil)
    } else {
      do {
        become(.stopped)
        try await startProcess()
        (startFailure, takenPort) = (nil, nil)
      } catch {
        startFailure = error.localizedDescription
        if case ServiceError.portInUse(let port) = error { takenPort = port }
      }
    }
    become(await process.state)
  }

  private func become(_ new: ServiceState) {
    if new.isUp, !state.isUp {
      upSince = .now
      ownSettingsRead = ownSettings.map(AppModel.changed)
    }
    if !new.isUp, state.isUp, let upSince { ranFor = .now - upSince }
    state = new
  }

  func stop() async {
    startedFor = []
    await stopProcess()
    become(await process.state)
  }

  func refreshDatabases() async {
    await work { $0.databases = try await $0.onDatabase { try $0.names() } }
  }

  func createDatabase(_ name: String) async {
    await work { model in
      try await model.onDatabase { try $0.create(name) }
      model.databases = try await model.onDatabase { try $0.names() }
    }
  }

  func loadDump(_ file: URL, into name: String) async {
    await work { try await $0.onDatabase { try $0.load(file, into: name) } }
  }

  func addUser(_ user: String, password: String, for name: String) async {
    await work { try await $0.onDatabase { try $0.addUser(user, password: password, for: name) } }
  }

  func saveDump(of name: String, to file: URL) async {
    await work { try await $0.onDatabase { try $0.save(name, to: file) } }
  }

  func refreshBackups(of name: String) {
    backups[name] = backupsFolder.map { Backups.list(in: $0(name)) } ?? []
  }

  @discardableResult
  func backUp(_ name: String, label: String = "") async -> URL? {
    guard let folder = backupsFolder?(name) else { return nil }
    guard let database, database.accepts(name) else {
      await saveDump(of: name, to: folder)
      return nil
    }
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = Backups.newFile(in: folder, label: label, suffix: database.backupSuffix)
    await saveDump(of: name, to: file)
    refreshBackups(of: name)
    if databaseFailure == nil { return file }
    try? FileManager.default.removeItem(atPath: file.path + ".partial")
    rmdir(folder.path)
    return nil
  }

  // note: the present state is saved first, so a restore can itself be undone from the list.
  func restore(_ backup: Backup, into name: String) async {
    guard await backUp(name, label: "before-restore") != nil else { return }
    await work { model in
      try await model.onDatabase { try $0.restore(backup.file, into: name) }
      model.databases = try await model.onDatabase { try $0.names() }
    }
    refreshBackups(of: name)
  }

  // note: a backup is saved first and stays in the Backups folder; a database made again
  // under the same name lists it.
  func deleteDatabase(_ name: String) async {
    guard await backUp(name, label: "before-delete") != nil else { return }
    await work { model in
      try await model.onDatabase { try $0.delete(name) }
      model.databases = try await model.onDatabase { try $0.names() }
    }
  }

  func delete(_ backup: Backup, of name: String) {
    try? FileManager.default.removeItem(at: backup.file)
    refreshBackups(of: name)
  }

  func moveToTrash(_ backup: Backup, of name: String) {
    do {
      try movesToTrash?(backup.file)
      databaseFailure = nil
    } catch {
      databaseFailure = error.localizedDescription
    }
    refreshBackups(of: name)
  }

  private func onDatabase<Result: Sendable>(
    _ action: @escaping @Sendable (Database) throws -> Result
  ) async throws -> Result {
    guard let database else { throw CancellationError() }
    return try await Task.detached { try action(database) }.value
  }

  private func work(_ action: (ServiceModel) async throws -> Void) async {
    guard database != nil else { return }
    while isWorkingOnDatabases { try? await Task.sleep(for: .milliseconds(20)) }
    guard case .running = state else {
      databaseFailure = localized("\(title) is not running.")
      return
    }
    isWorkingOnDatabases = true
    defer { isWorkingOnDatabases = false }
    do {
      try await action(self)
      databaseFailure = nil
    } catch {
      let said = (error as? ToolFailure)?.output.trimmingCharacters(in: .whitespacesAndNewlines)
      databaseFailure = said.flatMap { $0.isEmpty ? nil : $0 } ?? error.localizedDescription
    }
  }
}
