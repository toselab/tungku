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
  public static func steps(in folder: URL, hasDatabase: Bool) -> [SetupStep] {
    let files = FileManager.default
    let has = { (name: String) in files.fileExists(atPath: folder.appending(path: name).path) }
    let text = { (name: String) in
      try? String(contentsOf: folder.appending(path: name), encoding: .utf8)
    }
    let node = has("pnpm-lock.yaml") ? "pnpm" : has("bun.lock") || has("bun.lockb") ? "bun" : "npm"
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
    return await withCheckedContinuation { done in
      process.terminationHandler = { done.resume(returning: $0.terminationStatus) }
      do { try process.run() } catch { done.resume(returning: -1) }
    }
  }
}
