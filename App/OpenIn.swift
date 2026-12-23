import AppKit

enum OpenIn {
  static let editors = [
    "com.microsoft.VSCode", "com.vscodium", "com.todesktop.230313mzl4w4u92", "dev.zed.Zed",
    "com.sublimetext.4", "com.jetbrains.PhpStorm", "com.panic.Nova", "com.apple.dt.Xcode",
  ]
  static let terminals = [
    "com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty",
    "dev.warp.Warp-Stable",
  ]

  static let browsers = [
    "com.apple.Safari", "com.google.Chrome", "org.mozilla.firefox", "com.brave.Browser",
    "com.microsoft.edgemac", "company.thebrowser.Browser",
  ]

  @MainActor static func installed(_ known: [String]) -> [URL] {
    known.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
  }

  @MainActor static func chosen(with key: String) -> URL? {
    AppModel.settings.string(forKey: key)
      .flatMap { FileManager.default.fileExists(atPath: $0) ? URL(filePath: $0) : nil }
  }

  @MainActor static func app(chosenWith key: String, among known: [String]) -> URL? {
    chosen(with: key) ?? installed(known).first
  }

  @MainActor static var editor: URL? { app(chosenWith: "editorApp", among: editors) }
  @MainActor static var terminal: URL? { app(chosenWith: "terminalApp", among: terminals) }

  @MainActor @discardableResult static func browse(_ address: URL) -> Bool {
    guard let browser = chosen(with: "browserApp") else { return NSWorkspace.shared.open(address) }
    NSWorkspace.shared.open(
      [address], withApplicationAt: browser, configuration: NSWorkspace.OpenConfiguration())
    return true
  }

  static func name(of app: URL) -> String { app.deletingPathExtension().lastPathComponent }

  @MainActor static func open(_ folder: URL, with app: URL) {
    NSWorkspace.shared.open(
      [folder], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
  }
}
