import Foundation

public struct SetupStep: Identifiable, Equatable, Sendable {
  public let title: String
  public let command: String
  public var isOn: Bool
  public var id: String { command }
}

// note: what a project that was only copied or cloned still needs before it runs, found from the
// files in its folder. Each step is one command run in that folder with the app's commands; a
// step whose result is already there (vendor, node_modules, .env) is left out.
public enum ProjectSetup {
  // note: a project of Yarn, which the app does not bring, gets its packages from npm.
  public static func packageManager(of folder: URL) -> (name: String, lockFile: String?) {
    let known = [
      ("pnpm", "pnpm-lock.yaml"), ("bun", "bun.lock"), ("bun", "bun.lockb"),
      ("npm", "package-lock.json"), ("npm", "yarn.lock"),
    ]
    let found = known.first {
      FileManager.default.fileExists(atPath: folder.appending(path: $0.1).path)
    }
    return found.map { ($0.0, $0.1) } ?? ("npm", nil)
  }

  public static func steps(in folder: URL, hasDatabase: Bool) -> [SetupStep] {
    let files = FileManager.default
    let has = { (name: String) in files.fileExists(atPath: folder.appending(path: name).path) }
    let text = { (name: String) in
      try? String(contentsOf: folder.appending(path: name), encoding: .utf8)
    }
    let node = packageManager(of: folder).name
    let scripts =
      (text("package.json")?.data(using: .utf8))
      .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
      .flatMap { $0["scripts"] as? [String: Any] }
    let lacksKey =
      (text(".env") ?? text(".env.example"))?.split(separator: "\n")
      .contains { $0.wholeMatch(of: /APP_KEY=\s*/) != nil } == true
    var steps: [SetupStep] = []
    let step = { (isWanted: Bool, title: String, command: String, isOn: Bool) in
      if isWanted { steps.append(SetupStep(title: title, command: command, isOn: isOn)) }
    }
    step(
      has(".env.example") && !has(".env"), localized("Copy .env.example to .env"),
      "cp .env.example .env", true)
    step(
      has("composer.json") && !has("vendor/autoload.php"),
      localized("Install the PHP packages"), "composer install", true)
    step(
      has("artisan") && lacksKey, localized("Make the app's key"), "php artisan key:generate",
      true)
    step(
      has("artisan"), localized("Run the database migrations"),
      "php artisan migrate --no-interaction", hasDatabase)
    step(
      has("package.json") && !has("node_modules"), localized("Install the Node packages"),
      "\(node) install", true)
    step(
      scripts?["build"] != nil, localized("Build the front end"), "\(node) run build", true)
    step(
      has("Gemfile") && !has("vendor/bundle"), localized("Install the Ruby gems"),
      "bundle install", true)
    step(
      has("requirements.txt") && !has(".venv"), localized("Make a Python environment"),
      "python3 -m venv .venv", true)
    step(
      has("requirements.txt") && !has(".venv"), localized("Install the Python packages"),
      ".venv/bin/pip install -r requirements.txt", true)
    step(
      has("mix.exs") && !has("deps"), localized("Fetch the Elixir packages"), "mix deps.get",
      true)
    step(
      has("go.mod") && !has("vendor"), localized("Fetch the Go modules"), "go mod download",
      true)
    return steps
  }

  // note: one step, to its end; what it prints is added to the log, and the answer is its
  // exit status.
  public static func run(
    _ step: SetupStep, in folder: URL, environment: [String: String], log: URL
  ) async -> Int32 {
    let files = FileManager.default
    if !files.fileExists(atPath: log.path) { files.createFile(atPath: log.path, contents: nil) }
    guard let output = try? FileHandle(forWritingTo: log) else { return -1 }
    defer { try? output.close() }
    _ = try? output.seekToEnd()
    try? output.write(contentsOf: Data("$ \(step.command)\n".utf8))
    let process = Process()
    process.executableURL = URL(filePath: "/bin/sh")
    process.arguments = ["-c", step.command]
    process.currentDirectoryURL = folder
    process.environment = environment
    (process.standardOutput, process.standardError) = (output, output)
    process.standardInput = FileHandle.nullDevice
    return await withTaskCancellationHandler {
      await withCheckedContinuation { done in
        guard !Task.isCancelled else { return done.resume(returning: -1) }
        process.terminationHandler = { done.resume(returning: $0.terminationStatus) }
        do { try process.run() } catch { return done.resume(returning: -1) }
        if Task.isCancelled { process.terminate() }
      }
    } onCancel: {
      if process.isRunning { process.terminate() }
    }
  }
}

// note: the ranges composer.json and package.json write: ^ ~ comparisons, 8.2.*, 7.4 - 8.3, a
// comma or a space for "and", || for "or". Read a little wider than their own tools read them
// (a bare 8.2 is every 8.2), and nil for what is not understood: no answer is better than a
// false one.
public enum VersionRange {
  public static func allows(
    _ version: String, by range: String, isNode: Bool = false
  ) -> Bool? {
    let own = numbers(version)
    var isAllowed = false
    for part in range.replacing("||", with: "|").split(
      separator: "|", omittingEmptySubsequences: false)
    {
      let text = part.replacing(/(\S+)\s+-\s+(\S+)/) { ">=\($0.1) <=\($0.2)" }
        .replacing(/(>=|<=|!=|==|[<>=^~])\s+/) { "\($0.1)" }
      let asked = text.split { $0 == "," || $0.isWhitespace }
      let met = asked.map { holds($0, own, isNode: isNode) }
      guard !met.isEmpty, met.allSatisfy({ $0 != nil }) else { return nil }
      isAllowed = isAllowed || met.allSatisfy { $0 == true }
    }
    return isAllowed
  }

  private static func numbers(_ version: some StringProtocol) -> [Int] {
    version.split(separator: ".").prefix { $0.allSatisfy(\.isNumber) }.compactMap { Int($0) }
  }

  private static func holds(_ asked: Substring, _ own: [Int], isNode: Bool) -> Bool? {
    if asked == "*" || asked == "x" { return true }
    let form = /(>=|<=|!=|==|[<>=^~])?v?(\d+(?:\.\d+)*)(\.[*xX])*(?:[-@+][\w.-]+)?/
    guard let match = asked.wholeMatch(of: form) else { return nil }
    let wanted = numbers(match.2)
    let isFrom = { (low: [Int]) in !own.lexicographicallyPrecedes(low) || own.starts(with: low) }
    let starts = own.starts(with: wanted)
    let isBelow = { (count: Int) in
      let kept = Array(wanted.prefix(max(1, count)))
      return own.lexicographicallyPrecedes(kept.dropLast() + [kept.last! + 1])
    }
    return switch match.1 {
    case ">=": isFrom(wanted)
    case ">": isFrom(wanted) && own != wanted
    case "<": own.lexicographicallyPrecedes(wanted) && !starts
    case "<=": own.lexicographicallyPrecedes(wanted) || starts
    case "!=": !starts
    case "^": isFrom(wanted) && isBelow(wanted.first == 0 ? 2 : 1)
    case "~":
      isFrom(wanted) && isBelow(isNode ? min(2, wanted.count) : wanted.count - 1)
    default: starts
    }
  }
}
