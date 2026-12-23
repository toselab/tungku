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
}
