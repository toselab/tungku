import Foundation

public struct InstalledProgram: Equatable, Sendable {
  public var name: String
  public var version: String
  public var directory: URL
  public var build: Int

  public init(name: String, version: String, directory: URL, build: Int = 1) {
    self.name = name
    self.version = version
    self.directory = directory
    self.build = build
  }

  public var majorVersion: String { String(version.prefix { $0 != "." }) }
}

public struct Locations: Sendable {
  public var root: URL
  public var logs: URL

  public init(root: URL, logs: URL? = nil) {
    self.root = root
    self.logs = logs ?? root.appending(path: "logs")
  }

  public var programs: URL { root.appending(path: "programs") }

  // note: one running app per data folder: a second one would stop the first one's services
  // as leftovers. The lock is never given back; it ends with the process, also after a crash.
  public func claim() -> Bool {
    try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let descriptor = open(root.appending(path: "lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
    return descriptor < 0 || flock(descriptor, LOCK_EX | LOCK_NB) == 0
  }

  public var backups: URL { root.appending(path: "backups") }

  // note: programs can be downloaded again, so Time Machine leaves them out; data,
  // backups and settings stay in.
  public func keepProgramsOutOfBackups() {
    var folder = programs
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try? folder.setResourceValues(values)
  }

  public static func size(of folder: URL) -> Int {
    let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .isRegularFileKey]
    guard
      let files = FileManager.default.enumerator(
        at: folder, includingPropertiesForKeys: keys, options: [], errorHandler: nil)
    else { return 0 }
    var total = 0
    for case let file as URL in files {
      let values = try? file.resourceValues(forKeys: Set(keys))
      if values?.isRegularFile == true { total += values?.totalFileAllocatedSize ?? 0 }
    }
    return total
  }

  // note: a log over the limit keeps its last part, from a whole line on. Every writer
  // appends, so a running server goes on at the new end.
  public func trimLogs(over limit: Int = 20_000_000, to kept: Int = 5_000_000) {
    for name in (try? FileManager.default.contentsOfDirectory(atPath: logs.path)) ?? []
    where name.hasSuffix(".log") {
      let file = logs.appending(path: name)
      guard let size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize,
        size > limit, let handle = try? FileHandle(forUpdating: file)
      else { continue }
      defer { try? handle.close() }
      try? handle.seek(toOffset: UInt64(size - kept))
      guard var tail = try? handle.readToEnd() else { continue }
      if let end = tail.firstIndex(of: 10) { tail = tail[(end + 1)...] }
      try? handle.truncate(atOffset: 0)
      try? handle.write(contentsOf: tail)
    }
  }

  public func service(_ folder: String) -> URL { root.appending(path: "services/\(folder)") }

  public func installed(_ name: String) -> InstalledProgram? { allInstalled(name).last }

  public func allInstalled(_ name: String) -> [InstalledProgram] {
    let folders = (try? FileManager.default.contentsOfDirectory(atPath: programs.path)) ?? []
    return
      folders
      .filter { $0.hasPrefix("\(name)-") }
      .map { String($0.dropFirst(name.count + 1)) }
      .sorted { $0.compare($1, options: .numeric) == .orderedAscending }
      .map { version in
        let directory = programs.appending(path: "\(name)-\(version)")
        let recorded = try? String(
          contentsOf: directory.appending(path: Self.buildFile), encoding: .utf8)
        return InstalledProgram(
          name: name, version: version, directory: directory,
          build: recorded.flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 1)
      }
  }

  // note: a program installed before the list's build number was recorded counts as build 1.
  public static let buildFile = ".build"
}
