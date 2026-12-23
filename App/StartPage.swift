import Core
import SwiftUI

extension AppModel {
  nonisolated static let startName = appName.lowercased()

  var startSite: Site {
    Site(name: Self.startName, folder: dataFolder.appending(path: "services/start/pages"))
  }

  var startAddress: URL? { webService == nil ? nil : address(of: startSite) }

  nonisolated static let guideLanguages = languages.map(\.code)

  var guideLanguage: String {
    Bundle.main.preferredLocalizations.first { Self.guideLanguages.contains($0) } ?? "en"
  }

  var startPage: String { guide(in: guideLanguage) }

  // note: the guide is one file in the app, the same on every Mac until the next version. Its
  // script (topics, search) and its pictures are in the page: it asks nothing of the app and
  // loads nothing from elsewhere. What is filled in when it is written is the name, the
  // command with its path, the version, the port of this copy's addresses, the source's
  // address, and the makers' marks and colours the page names. Another language is the same
  // file with the part between its two `texts` marks taken from `Guide.<language>.html`.
  func guide(in language: String) -> String {
    let read = { (name: String) in
      Bundle.main.url(forResource: name, withExtension: "html")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    }
    var guide = read("Guide") ?? ""
    if language != "en", let texts = read("Guide.\(language)"),
      let from = guide.range(of: "<!--texts-->\n"), let to = guide.range(of: "<!--/texts-->")
    {
      guide.replaceSubrange(from.upperBound..<to.lowerBound, with: texts)
    }
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString")
    let symbols = marks.filter { guide.contains("#m-\($0.key)\"") }.sorted { $0.key < $1.key }
      .map { "<symbol id=\"m-\($0.key)\" viewBox=\"0 0 24 24\"><path d=\"\($0.value)\"/></symbol>" }
    let colours = Set(guide.matches(of: /\bt-([a-z0-9]+)/).map { String($0.1) }).sorted()
      .compactMap { name in
        NSColor(named: "tint-\(name)")?.usingColorSpace(.sRGB).map {
          ".t-\(name){background-color:#"
            + [$0.redComponent, $0.greenComponent, $0.blueComponent]
            .map { String(format: "%02x", Int(($0 * 255).rounded())) }.joined() + "}"
        }
      }
    let filled =
      "<svg width=\"0\" height=\"0\" style=\"position:absolute\" aria-hidden=\"true\">"
      + symbols.joined() + "</svg><style>" + colours.joined() + "</style>"
    let isRightToLeft =
      Locale.Language(identifier: language).characterDirection == .rightToLeft
    let options = Self.languages.map {
      "<option value=\"\($0.code).html\" lang=\"\($0.code)\">\($0.name)</option>"
    }
    return guide.replacing("{lang}", with: language)
      .replacing("{dir}", with: isRightToLeft ? "rtl" : "ltr")
      .replacing("{languages}", with: options.joined())
      .replacing("{marks}", with: filled).replacing("{name}", with: appName)
      .replacing("{command}", with: Self.startName).replacing("{bin}", with: ownCommand.path)
      .replacing("{source}", with: Legal.source)
      .replacing("{port}", with: httpsPort == 443 ? "" : ":\(httpsPort)")
      .replacing("{version}", with: version as? String ?? "")
  }

  func writeStartPage() {
    let folder = startSite.folder
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    if iconFolders.insert(folder).inserted {
      var frame = NSRect(x: 0, y: 0, width: 512, height: 512)
      let icon = Bundle.main.image(forResource: "AppIcon")?
        .cgImage(forProposedRect: &frame, context: nil, hints: nil)
        .map(NSBitmapImageRep.init(cgImage:))
      try? icon?.representation(using: .png, properties: [:])?
        .write(to: folder.appending(path: "icon.png"), options: .atomic)
    }
    for language in Self.guideLanguages {
      let page = Data(guide(in: language).utf8)
      for name in language == guideLanguage ? [language, "index"] : [language] {
        try? page.write(to: folder.appending(path: "\(name).html"), options: .atomic)
      }
    }
    writeSkill()
  }

  var skillsFolder: URL { locations.root.appending(path: "skill") }

  func skillFolder(in language: String) -> URL {
    skillsFolder.appending(
      path: AgentSkill.name(command: Self.startName, language: language, version: appVersion))
  }

  var skillFolder: URL { skillFolder(in: guideLanguage) }

  // note: the skill is one file per language in the app, as the guide is: `Skill.md` in English
  // and `Skill.<code>.md`, line for line. A folder's name holds the language and the version,
  // so a copy a person keeps says what it is; the app's own folders of other versions go.
  func skill(in language: String) -> String {
    let file =
      Bundle.main.url(forResource: "Skill.\(language)", withExtension: "md")
      ?? Bundle.main.url(forResource: "Skill", withExtension: "md")
    let commands = Self.usage.map { AgentSkill.line(Self.startName, $0.words, $0.meaning) }
    return (file.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "")
      .replacing("{skill}", with: skillFolder(in: language).lastPathComponent)
      .replacing("{language}", with: language).replacing("{app}", with: appName)
      .replacing("{command}", with: Self.startName).replacing("{version}", with: appVersion)
      .replacing("{bin}", with: launcherFolder.path)
      .replacing("{guide}", with: startAddress?.absoluteString ?? "https://\(Self.startName).local")
      .replacing("{commands}", with: commands.joined(separator: "\n"))
  }

  func writeSkill() {
    let files = FileManager.default
    let folders = Self.guideLanguages.map { (language: $0, folder: skillFolder(in: $0)) }
    for (language, folder) in folders {
      try? files.createDirectory(at: folder, withIntermediateDirectories: true)
      try? Data(skill(in: language).utf8)
        .write(to: folder.appending(path: "SKILL.md"), options: .atomic)
    }
    for agent in agentConnections where !agent.links(into: skillsFolder).isEmpty {
      try? agent.link(skillFolder, of: skillsFolder)
    }
    let kept = Set(folders.map(\.folder.lastPathComponent))
    for old in (try? files.contentsOfDirectory(atPath: skillsFolder.path)) ?? []
    where !kept.contains(old) {
      try? files.removeItem(at: skillsFolder.appending(path: old))
    }
  }

  func openGuide() {
    let file = startSite.folder.appending(path: "index.html")
    OpenIn.browse(webService?.isRunning == true ? startAddress ?? file : file)
  }
}

@MainActor private var iconFolders: Set<URL> = []

private let marks: [String: String] =
  Bundle.main.url(forResource: "Marks", withExtension: "json")
  .flatMap { try? Data(contentsOf: $0) }
  .flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
