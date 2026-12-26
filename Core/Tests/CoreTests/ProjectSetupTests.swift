import Foundation
import Testing

@testable import Core

@Suite struct ProjectSetupTests {
  @Test func theStepsComeFromTheFolderAndAStepRunsThere() async throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appending(path: "p s \(UUID().uuidString.prefix(8))")
    defer { try? files.removeItem(at: root) }
    try files.createDirectory(at: root, withIntermediateDirectories: true)
    #expect(ProjectSetup.steps(in: root, hasDatabase: true).isEmpty)

    let write = { (name: String, text: String) in
      try text.write(to: root.appending(path: name), atomically: true, encoding: .utf8)
    }
    try write(".env.example", "APP_NAME=Shop\nAPP_KEY=\n")
    try write("composer.json", "{}")
    try write("artisan", "")
    try write("package.json", #"{"scripts": {"build": "vite build"}}"#)
    try write("pnpm-lock.yaml", "")
    let steps = ProjectSetup.steps(in: root, hasDatabase: false)
    #expect(
      steps.map(\.command) == [
        "cp .env.example .env", "composer install", "php artisan key:generate",
        "php artisan migrate --no-interaction", "pnpm install", "pnpm run build",
      ])
    #expect(steps.filter { !$0.isOn }.map(\.command) == ["php artisan migrate --no-interaction"])
    #expect(ProjectSetup.steps(in: root, hasDatabase: true).filter { !$0.isOn }.isEmpty)

    let log = root.appending(path: "setup.log")
    let environment = ["PATH": "/usr/bin:/bin", "MARK": "from the site"]
    #expect(await ProjectSetup.run(steps[0], in: root, environment: environment, log: log) == 0)
    let said = SetupStep(title: "Say", command: "echo $MARK; exit 3", isOn: true)
    #expect(await ProjectSetup.run(said, in: root, environment: environment, log: log) == 3)
    let own = root.appending(path: "cancelled.log")
    let long = SetupStep(title: "Wait", command: "exec sleep 60", isOn: true)
    let work = Task {
      await ProjectSetup.run(long, in: root, environment: environment, log: own)
    }
    let begun = ContinuousClock.now
    try await Task.sleep(for: .milliseconds(300))
    work.cancel()
    #expect(await work.value != 0 && ContinuousClock.now - begun < .seconds(20))
    #expect(
      try String(contentsOf: log, encoding: .utf8)
        == "$ cp .env.example .env\n$ echo $MARK; exit 3\nfrom the site\n")
    try files.createDirectory(
      at: root.appending(path: "node_modules"), withIntermediateDirectories: true)
    try write("vendor", "")
    try write(".env", "APP_KEY=base64:abc\n")
    #expect(
      ProjectSetup.steps(in: root, hasDatabase: true).map(\.command) == [
        "composer install", "php artisan migrate --no-interaction", "pnpm run build",
      ])
  }

  @Test func aVersionIsHeldAgainstWhatAProjectAsksFor() {
    for (range, version, isAllowed) in [
      ("^8.2", "8.5.14", true), ("^8.2", "8.1.30", false), ("^8.2", "9.0.0", false),
      ("^8.2.5", "8.2.4", false), ("^0.3", "0.4.0", false), (">=8.1", "8.5.14", true),
      (">= 8.1 <8.4", "8.4.1", false), (">=8.1,<8.5", "8.4.16", true),
      ("^7.4 || ^8.0", "7.4.33", true), ("^7.4|^8.3", "8.2.1", false),
      ("~8.2.0", "8.2.30", true), ("~8.2.0", "8.3.0", false), ("~8.1", "8.5.14", true),
      ("8.3.*", "8.3.29", true), ("8.3.*", "8.4.1", false), ("7.4 - 8.3", "8.3.29", true),
      ("7.4 - 8.3", "8.4.1", false), ("*", "8.5.14", true), (">8.4 !=8.5.1", "8.5.1", false),
      ("<=8.3", "8.3.29", true), ("20.x", "20.19.0", true), ("20.x", "26.1.0", false),
      ("v22", "22.4.1", true), ("^20.19.0 || >=22.12.0", "22.11.0", false),
      ("^8.2@dev", "8.3.1", true),
    ] {
      #expect(VersionRange.allows(version, by: range) == isAllowed, "\(version) by \(range)")
    }
    #expect(VersionRange.allows("18.4.0", by: "~18.2") == true)
    #expect(VersionRange.allows("18.4.0", by: "~18.2", isNode: true) == false)
    for unknown in ["lts/*", "dev-main", ">=a", "", "^"] {
      #expect(VersionRange.allows("8.5.1", by: unknown) == nil, "\(unknown)")
    }
  }
}
