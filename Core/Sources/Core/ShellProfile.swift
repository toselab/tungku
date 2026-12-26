import Foundation

public struct Shell: Identifiable, Sendable {
  public let id: String
  public let file: URL

  public init(id: String, file: URL) {
    self.id = id
    self.file = file
  }

  public func lines(for folder: URL, appName: String) -> [String] {
    let zsh = ShellProfile.lines(for: folder, appName: appName)
    return id == "fish" ? [zsh[0], "set -gx PATH \"\(folder.path)\" $PATH"] : zsh
  }
}

// note: zsh is the shell of a new Mac account; bash and fish are offered beside it, other
// shells get the line by hand.
public enum ShellProfile {
  public static let file = URL.homeDirectory.appending(path: ".zshrc")

  // note: bash reads only the first of its three files that exists, so the line goes there;
  // fish gets a file of its own, and only when fish has a settings folder. zsh reads .zshenv
  // also when it is not interactive, as when an editor or a script starts it.
  public static func others(home: URL = .homeDirectory, appName: String) -> [Shell] {
    let has = { (name: String) in
      FileManager.default.fileExists(atPath: home.appending(path: name).path)
    }
    let bash = [".bash_profile", ".bash_login", ".profile"].first(where: has) ?? ".bash_profile"
    let fish = ".config/fish/conf.d/\(appName.lowercased()).fish"
    return [Shell(id: "bash", file: home.appending(path: bash))]
      + (has(".config/fish") ? [Shell(id: "fish", file: home.appending(path: fish))] : [])
      + [Shell(id: "zshenv", file: home.appending(path: ".zshenv"))]
  }

  public static func lines(for folder: URL, appName: String) -> [String] {
    [
      "# \(appName): php, composer, node and the database commands",
      "export PATH=\"\(folder.path):$PATH\"",
    ]
  }

  public static func has(_ lines: [String], in file: URL) -> Bool {
    lines.last.map { text(of: file).contains($0) } ?? false
  }

  public static func set(_ isOn: Bool, _ lines: [String], in file: URL) throws {
    let target = file.resolvingSymlinksInPath()
    let before = text(of: target)
    var kept = before.filter { !lines.contains($0) }
    if isOn {
      while kept.last == "" { kept.removeLast() }
      kept += lines + [""]
    }
    guard kept != before else { return }
    let files = FileManager.default
    if target.pathExtension == "fish" {
      guard !kept.allSatisfy(\.isEmpty) else { return try files.removeItem(at: target) }
      try files.createDirectory(
        at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
    }
    let mode = try? files.attributesOfItem(atPath: target.path)[.posixPermissions]
    try kept.joined(separator: "\n").write(to: target, atomically: true, encoding: .utf8)
    if let mode { try files.setAttributes([.posixPermissions: mode], ofItemAtPath: target.path) }
  }

  private static func text(of file: URL) -> [String] {
    ((try? String(contentsOf: file, encoding: .utf8)) ?? "")
      .split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
  }
}
