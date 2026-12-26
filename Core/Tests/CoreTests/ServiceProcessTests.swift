import Foundation
import Testing

@testable import Core

@Suite struct ServiceProcessTests {
  let log = FileManager.default.temporaryDirectory
    .appending(path: "core-tests-\(UUID().uuidString).log")

  func service(_ executable: String, _ arguments: String...) -> ServiceProcess {
    ServiceProcess(
      ServiceCommand(executable: URL(filePath: executable), arguments: arguments, log: log))
  }

  func next(
    _ service: ServiceProcess, where matches: @Sendable (ServiceState) -> Bool
  ) async -> ServiceState? {
    for await state in service.states where matches(state) { return state }
    return nil
  }

  func isAlive(_ pid: Int32) -> Bool { kill(pid, 0) == 0 }

  @Test func startsAndStops() async throws {
    defer { try? FileManager.default.removeItem(at: log) }
    let service = service("/bin/sleep", "30")
    try await service.start()
    guard case .running(let pid) = await service.state else {
      Issue.record("not running")
      return
    }
    #expect(isAlive(pid))
    await service.stop()
    #expect(await service.state == .stopped)
    #expect(!isAlive(pid))
  }

  @Test func aCommandThatStopsItsGroupEndsWhatItStarted() async throws {
    let marker = log.appendingPathExtension("child")
    defer { for file in [log, marker] { try? FileManager.default.removeItem(at: file) } }
    var command = ServiceCommand(
      executable: URL(filePath: "/bin/sh"),
      arguments: ["-c", "sleep 30 & echo $! >\"$0\"; wait", marker.path], log: log)
    command.stopsGroup = true
    let service = ServiceProcess(command)
    try await service.start()
    var child: pid_t?
    for _ in 0..<60 where child == nil {
      child = (try? String(contentsOf: marker, encoding: .utf8))
        .flatMap { pid_t($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
      if child == nil { try await Task.sleep(for: .milliseconds(50)) }
    }
    let started = try #require(child)
    #expect(isAlive(started))
    await service.stop()
    #expect(!isAlive(started))
  }

  @Test func reportsAnExitItDidNotAskFor() async throws {
    defer { try? FileManager.default.removeItem(at: log) }
    let service = service("/bin/sh", "-c", "exit 3")
    try await service.start()
    let state = await next(service) { $0 != .stopped && !isRunning($0) }
    #expect(state == .exited(status: 3))
  }

  @Test func startsAgainAfterAnUnexpectedStopAndNotAfterACleanOne() async throws {
    let marker = log.appendingPathExtension("marker")
    defer { for file in [log, marker] { try? FileManager.default.removeItem(at: file) } }
    var command = ServiceCommand(
      executable: URL(filePath: "/bin/sh"),
      arguments: [
        "-c", "if [ -e \"$0\" ]; then exec sleep 30; fi; : >\"$0\"; sleep 0.3; exit 3",
        marker.path,
      ], log: log)
    command.revivesAfter = .milliseconds(100)
    let service = ServiceProcess(command)
    try await service.start()
    #expect(await next(service) { $0 == .exited(status: 3) } != nil)
    guard case .running = await next(service, where: { isRunning($0) }) else {
      Issue.record("not started again")
      return
    }
    await service.stop()
    #expect(await service.state == .stopped)
    #expect(try String(contentsOf: log, encoding: .utf8).contains("Starting it again"))

    command.arguments = ["-c", "sleep 0.3"]
    let clean = ServiceProcess(command)
    try await clean.start()
    #expect(await next(clean) { $0 == .exited(status: 0) } != nil)
    try await Task.sleep(for: .milliseconds(2500))
    #expect(await clean.state == .exited(status: 0))
  }

  @Test(.timeLimit(.minutes(1))) func aCommandThatEndsWithoutAnErrorIsStartedAgain() async throws {
    let marker = log.appendingPathExtension("marker")
    defer { for file in [log, marker] { try? FileManager.default.removeItem(at: file) } }
    var command = ServiceCommand(
      executable: URL(filePath: "/bin/sh"),
      arguments: [
        "-c", "if [ -e \"$0\" ]; then exec sleep 30; fi; : >\"$0\"; sleep 0.3", marker.path,
      ], log: log)
    command.revivesAfter = .milliseconds(100)
    command.revivesCleanExit = true
    let service = ServiceProcess(command)
    try await service.start()
    var seen: [ServiceState] = [await service.state]
    for await state in service.states {
      seen.append(state)
      if seen.contains(where: \.isStarting), isRunning(state) { break }
      if case .exited = state { break }
    }
    #expect(seen.last.map(isRunning) == true && seen.allSatisfy(\.isUp), "\(seen)")
    await service.stop()
    #expect(await service.state == .stopped)
    let said = try String(contentsOf: log, encoding: .utf8)
    #expect(said.contains("Ended by itself (status 0). Starting it again."), "\(said)")

    try FileManager.default.removeItem(at: marker)
    let stopped = ServiceProcess(command)
    try await stopped.start()
    #expect(await next(stopped) { $0.isStarting } != nil)
    await stopped.stop()
    #expect(await stopped.state == .stopped)
    try await Task.sleep(for: .milliseconds(2500))
    #expect(await stopped.state == .stopped)

    command.arguments = ["-c", ":"]
    let oneShot = ServiceProcess(command)
    try await oneShot.start()
    try await Task.sleep(for: .milliseconds(2500))
    #expect(await oneShot.state == .exited(status: 0))

    command.arguments = ["-c", "echo run; sleep 0.2"]
    try Data().write(to: log)
    let often = ServiceProcess(command)
    try await often.start()
    #expect(await next(often) { $0 == .exited(status: 0) } != nil)
    let runs = try String(contentsOf: log, encoding: .utf8)
    #expect(runs.split(separator: "\n").filter { $0 == "run" }.count == 4, "\(runs)")
    #expect(runs.contains("Ended by itself (status 0) for the fourth time in ten minutes."))
  }

  @Test(.timeLimit(.minutes(1))) func aCleanEndAfterALongRunIsAlwaysStartedAgain() async throws {
    defer { try? FileManager.default.removeItem(at: log) }
    var command = ServiceCommand(
      executable: URL(filePath: "/bin/sh"), arguments: ["-c", "echo run; sleep 0.3"], log: log)
    command.revivesAfter = .milliseconds(100)
    command.revivesCleanExit = true
    command.sparesCleanExitAfter = .milliseconds(200)
    let runs = { [log] in
      try String(contentsOf: log, encoding: .utf8).split(separator: "\n").count { $0 == "run" }
    }
    let service = ServiceProcess(command)
    try await service.start()
    while try runs() < 6, await service.state.isUp {
      try await Task.sleep(for: .milliseconds(50))
    }
    #expect(try runs() >= 6)
    await service.stop()

    command.arguments = ["-c", "echo run; sleep 0.3; exit 1"]
    try Data().write(to: log)
    let crashing = ServiceProcess(command)
    try await crashing.start()
    let limit = "(status 1) for the fourth time in ten minutes."
    while try !String(contentsOf: log, encoding: .utf8).contains(limit) {
      try await Task.sleep(for: .milliseconds(50))
    }
    #expect(try runs() == 4)
  }

  @Test func aLongLogKeepsItsLastWholeLines() throws {
    let folder = FileManager.default.temporaryDirectory
      .appending(path: "core-logs-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let lines = (1...300).map { "line \($0)" }
    let file = folder.appending(path: "server.log")
    try (lines.joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
    let locations = Locations(root: folder, logs: folder)
    locations.trimLogs(over: 1000, to: 300)
    let kept = try String(contentsOf: file, encoding: .utf8).split(separator: "\n")
    #expect(kept.count < 40 && kept.last == "line 300" && kept.first?.hasPrefix("line 2") == true)
    locations.trimLogs(over: 1000, to: 300)
    let again = try String(contentsOf: file, encoding: .utf8).split(separator: "\n")
    #expect(again.count == kept.count)
  }

  @Test func writesOutputToTheLog() async throws {
    defer { try? FileManager.default.removeItem(at: log) }
    let service = service("/bin/sh", "-c", "echo out; echo err >&2")
    try await service.start()
    _ = await next(service) { !isRunning($0) }
    #expect(try String(contentsOf: log, encoding: .utf8) == "out\nerr\n")
  }

  @Test func failsToStartAMissingProgram() async {
    defer { try? FileManager.default.removeItem(at: log) }
    let service = service("/nonexistent/program")
    await #expect(throws: (any Error).self) { try await service.start() }
    #expect(await service.state == .stopped)
  }

  @Test func aProgramThatLeavesAtOnceTakesWhatItStartedWithIt() async throws {
    defer { try? FileManager.default.removeItem(at: log) }
    let service = service("/bin/sh", "-c", "/bin/sleep 300 & echo $!; wait")
    try await service.start()
    var child: Int32?
    for _ in 0..<50 where child == nil {
      try await Task.sleep(for: .milliseconds(50))
      child = Int32(
        try String(contentsOf: log, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
      )
    }
    let pid = try #require(child)
    await service.stop()
    try await Task.sleep(for: .milliseconds(200))
    #expect(!isAlive(pid))
    if isAlive(pid) { kill(pid, SIGKILL) }
  }

  @Test func aKilledProgramLeavesNoChildrenBehind() async throws {
    defer { try? FileManager.default.removeItem(at: log) }
    let service = service("/bin/sh", "-c", "trap '' TERM; /bin/sleep 300 & echo $!; wait")
    try await service.start()
    var child: Int32?
    for _ in 0..<50 where child == nil {
      try await Task.sleep(for: .milliseconds(50))
      child = Int32(
        try String(contentsOf: log, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
      )
    }
    let pid = try #require(child)
    #expect(isAlive(pid))
    await service.stop(killAfter: .milliseconds(300))
    try await Task.sleep(for: .milliseconds(200))
    #expect(!isAlive(pid))
    if isAlive(pid) { kill(pid, SIGKILL) }
  }

  @Test func killsAProgramThatIgnoresTheStopSignal() async throws {
    defer { try? FileManager.default.removeItem(at: log) }
    let service = service("/bin/sh", "-c", "trap '' TERM; echo ready; while :; do :; done")
    try await service.start()
    guard case .running(let pid) = await service.state else {
      Issue.record("not running")
      return
    }
    while try String(contentsOf: log, encoding: .utf8).isEmpty { await Task.yield() }
    let clock = ContinuousClock()
    let waited = await clock.measure { await service.stop(killAfter: .milliseconds(200)) }
    #expect(waited >= .milliseconds(200))
    #expect(await service.state == .stopped)
    #expect(!isAlive(pid))
  }

  @Test func stopsWhatAnEarlierRunLeftBehind() async throws {
    let pidFile = log.appendingPathExtension("pid")
    defer { for file in [log, pidFile] { try? FileManager.default.removeItem(at: file) } }
    let command = ServiceCommand(
      executable: URL(filePath: "/bin/sleep"), arguments: ["30"], log: log, pidFile: pidFile)
    let earlier = ServiceProcess(command)
    try await earlier.start()
    guard case .running(let leftover) = await earlier.state else {
      Issue.record("not running")
      return
    }
    let later = ServiceProcess(command)
    try await later.start()
    #expect(!isAlive(leftover))
    guard case .running(let pid) = await later.state else {
      Issue.record("not running")
      return
    }
    #expect(try String(contentsOf: pidFile, encoding: .utf8) == "\(pid)")
    await later.stop()
    #expect(!FileManager.default.fileExists(atPath: pidFile.path))
  }

  @Test func leavesAloneAProcessThatIsNotItsProgram() async throws {
    let pidFile = log.appendingPathExtension("pid")
    defer { try? FileManager.default.removeItem(at: pidFile) }
    try "\(getpid())".write(to: pidFile, atomically: true, encoding: .utf8)
    let service = ServiceProcess(
      ServiceCommand(executable: URL(filePath: "/bin/sleep"), log: log, pidFile: pidFile))
    await service.stopLeftover()
    #expect(!FileManager.default.fileExists(atPath: pidFile.path))
  }
}

extension ServiceState {
  fileprivate var isStarting: Bool { if case .starting = self { true } else { false } }
}

private func isRunning(_ state: ServiceState) -> Bool {
  if case .running = state { true } else { false }
}
