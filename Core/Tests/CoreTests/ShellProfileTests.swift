import Foundation
import Testing

@testable import Core

@Suite struct ShellProfileTests {
  @Test func theLineIsAddedOnceAndRemovedWithoutTouchingTheRest() throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appending(path: "c z \(UUID().uuidString.prefix(8))")
    defer { try? files.removeItem(at: root) }
    try files.createDirectory(at: root, withIntermediateDirectories: true)
    let real = root.appending(path: "dotfiles zshrc")
    let profile = root.appending(path: ".zshrc")
    let own = "alias ll='ls -l'\nexport EDITOR=vi\n"
    try own.write(to: real, atomically: true, encoding: .utf8)
    try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: real.path)
    try files.createSymbolicLink(at: profile, withDestinationURL: real)
    let lines = ShellProfile.lines(for: root.appending(path: "data folder/bin"), appName: "Test")
    #expect(!ShellProfile.has(lines, in: profile))
    try ShellProfile.set(true, lines, in: profile)
    try ShellProfile.set(true, lines, in: profile)
    #expect(ShellProfile.has(lines, in: profile))
    let added = try String(contentsOf: real, encoding: .utf8)
    #expect(added == own + lines.joined(separator: "\n") + "\n")
    #expect(try files.destinationOfSymbolicLink(atPath: profile.path) == real.path)
    #expect(try files.attributesOfItem(atPath: real.path)[.posixPermissions] as? Int == 0o600)
    let path = try Tool.run(
      "/bin/zsh", ["-c", "source \"$1\"; print -r -- $PATH", "zsh", profile.path])
    #expect(path.hasPrefix(root.appending(path: "data folder/bin").path + ":"))
    try ShellProfile.set(false, lines, in: profile)
    #expect(try String(contentsOf: real, encoding: .utf8) == own)
    let missing = root.appending(path: "none/.zshrc")
    #expect(throws: (any Error).self) { try ShellProfile.set(true, lines, in: missing) }
    let fresh = root.appending(path: "fresh")
    try ShellProfile.set(true, lines, in: fresh)
    #expect(try String(contentsOf: fresh, encoding: .utf8) == lines.joined(separator: "\n") + "\n")
  }

  @Test func bashGetsItsFirstFileAndFishAFileOfItsOwn() throws {
    let files = FileManager.default
    let home = files.temporaryDirectory.appending(path: "sp \(UUID().uuidString.prefix(8))")
    defer { try? files.removeItem(at: home) }
    try files.createDirectory(at: home, withIntermediateDirectories: true)
    let first = ShellProfile.others(home: home, appName: "App")
    #expect(first.map(\.file.lastPathComponent) == [".bash_profile", ".zshenv"])
    try "export A=1\n".write(
      to: home.appending(path: ".profile"), atomically: true, encoding: .utf8)
    try files.createDirectory(
      at: home.appending(path: ".config/fish"), withIntermediateDirectories: true)
    let shells = ShellProfile.others(home: home, appName: "App")
    #expect(shells.map(\.id) == ["bash", "fish", "zshenv"])
    #expect(shells[2].file.path == home.appending(path: ".zshenv").path)
    #expect(shells[0].file.lastPathComponent == ".profile")
    #expect(shells[1].file.path.hasSuffix(".config/fish/conf.d/app.fish"))
    let folder = URL(filePath: "/a b/bin")
    for shell in shells {
      let lines = shell.lines(for: folder, appName: "App")
      try ShellProfile.set(true, lines, in: shell.file)
      #expect(ShellProfile.has(lines, in: shell.file))
    }
    #expect(
      try String(contentsOf: shells[1].file, encoding: .utf8)
        .contains("set -gx PATH \"/a b/bin\" $PATH"))
    let path = try Tool.run(
      "/usr/bin/env", ["ZDOTDIR=\(home.path)", "/bin/zsh", "-c", "print -r -- $PATH"])
    #expect(path.hasPrefix("/a b/bin:"), "a shell that is not interactive")
    for shell in shells {
      try ShellProfile.set(false, shell.lines(for: folder, appName: "App"), in: shell.file)
    }
    #expect(try String(contentsOf: shells[0].file, encoding: .utf8) == "export A=1\n")
    #expect(!files.fileExists(atPath: shells[1].file.path))
    #expect(!ShellProfile.has(shells[2].lines(for: folder, appName: "App"), in: shells[2].file))
  }
}
