import Foundation
import Testing

@testable import App

// note: every bold label of the guide must be found in the app's code, so a button renamed in
// the app fails here until the guide follows. A label that is not the app's (a topic's own
// words, a label of macOS, an example) is named below with the words the code must hold, if
// any. A label of another system (an iPhone's, Android's, Windows's) is written `<strong>`, which
// is not read here: the app's code never holds it. Known limit: plain text and the pictures'
// labels (`.mock`) are not read.
struct GuideTests {
  static let notInTheCode: [String: [String]] = [
    "Clone a project": [], "Connect an AI agent": [], "Make a database": [],
    "Open a site on a phone": [], "Run an app with its own server": [],
    "Serve a PHP project": [], "Start a new project": [], "Work in Terminal": [],
    "Take care.": [], "Welcome to {name}": [],
    "An agent can never remove a site, a database or a program.": [],
    "Alert Style": [], "Allow notifications": [], "Persistent": [], "Temporary": [],
    "Files & Folders": [], "Firewall": [], "File": [], "Help": [], "{name}": [],
    "MySQL 8.4": [], "PHP 8.5": [],
    "MySQL 8.4 stopped unexpectedly": [" stopped unexpectedly"],
    "3 stopped unexpectedly": [" stopped unexpectedly"],
    "Worker of shop did not start": [" of ", " did not start"],
    "The daily backup of MySQL 8.4 failed": ["The daily backup of ", " failed"],
    "The public link of shop ended": ["The public link of ", " ended"],
    "Also in bash": ["Also in \\(shell.id)"], "Also in fish": ["Also in \\(shell.id)"],
    "Open in Adminer": ["Open in \\(tool)"], "Set Up shop": ["Set Up \\(site.title"],
  ]

  @Test func everyBoldLabelOfTheGuideIsInTheAppsCode() throws {
    let repo = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    let read = { (path: String) in
      try String(contentsOf: repo.appending(path: path), encoding: .utf8)
    }
    var code = ""
    for folder in ["App", "Core/Sources/Core"] {
      for file in try FileManager.default.contentsOfDirectory(
        atPath: repo.appending(path: folder).path) where file.hasSuffix(".swift")
      {
        code += try read("\(folder)/\(file)")
      }
    }
    let guide = try read("App/Guide.html")
    var missing: Set<String> = []
    for found in guide.matches(of: /<b>(.*?)<\/b>/) where !found.1.contains("' +") {
      let label = found.1.replacing(/<[^>]+>/, with: "").replacing("&gt;", with: ">")
        .replacing("&amp;", with: "&")
      for part in label.split(separator: " > ").map(String.init) {
        let needles =
          Self.notInTheCode[part] ?? [part.replacing("{name}", with: "\\(appName)")]
        for needle in needles
        where !code.contains(needle) && !code.contains(needle.replacing(" …", with: " ")) {
          missing.insert(part)
        }
      }
    }
    #expect(missing.isEmpty, "\(missing.sorted())")
  }

  // note: a translation is `App/Guide.<language>.html`, the part of the guide between its two
  // `texts` marks, line for line as the English one. Its bold labels are compared with the table
  // of texts, `App/Localizable.xcstrings`: where the table has the English label, the same line
  // of the translation holds the table's words. Known limit: a label the table does not have (a
  // topic's own words, a label of macOS) is not compared, and neither is plain text. A label of
  // System Settings that is also a text of the app stays English where macOS has no such
  // language: `asMacOSShowsIt`.
  static let asMacOSShowsIt = ["bn": ["Notifications"]]
  static let app = URL(filePath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().appending(path: "App")

  static func texts() throws -> (english: String, others: [String: String]) {
    let guide = try String(contentsOf: app.appending(path: "Guide.html"), encoding: .utf8)
    let from = try #require(guide.range(of: "<!--texts-->\n"))
    let to = try #require(guide.range(of: "<!--/texts-->"))
    var others: [String: String] = [:]
    for file in try FileManager.default.contentsOfDirectory(atPath: app.path)
    where file.hasPrefix("Guide.") && file.hasSuffix(".html") && file != "Guide.html" {
      others[String(file.dropFirst(6).dropLast(5))] = try String(
        contentsOf: app.appending(path: file), encoding: .utf8)
    }
    return (String(guide[from.upperBound..<to.lowerBound]), others)
  }

  static func structure(of text: String) -> [(what: String, found: [String])] {
    let all = { (pattern: Regex<(Substring, Substring)>, text: String) in
      text.matches(of: pattern).map { String($0.1) }
    }
    let words = all(/<div id="words"([^>]*)>/, text).joined()
    return [
      ("ids", all(/\sid="([^"]*)"/, text)), ("links", all(/href="(#[^"]*)"/, text).sorted()),
      ("code blocks", all(/(?s)(<pre.*?<\/pre>)/, text)),
      ("classes", all(/class="([^"]*)"/, text)),
      ("languages", all(/(<select id="lang")[^>]*>\{languages\}<\/select>/, text)),
      ("filled keys of words", all(/\sdata-([a-z]+)="[^"]+"/, words).sorted()),
    ]
      + [
        "{name}", "{command}", "{bin}", "{version}", "{port}", "{source}", "{support}", "{query}",
      ].map { ($0, ["\(text.components(separatedBy: $0).count - 1)"]) }
  }

  @Test func everyTranslationOfTheGuideKeepsItsStructure() throws {
    let (english, others) = try Self.texts()
    let expected = Self.structure(of: english)
    for (code, text) in others {
      #expect(AppModel.guideLanguages.contains(code), "\(code) is no language of the guide")
      for (wanted, got) in zip(expected, Self.structure(of: text)) where wanted.found != got.found {
        let first = zip(got.found, wanted.found).first { $0 != $1 }
        Issue.record(
          """
          \(code), \(wanted.what): \(got.found.count) where the guide has \(wanted.found.count); \
          the first that differs: \(first.map { "\($0) for \($1)" } ?? "at the end")
          """)
      }
    }
  }

  static func labels(of text: String) -> [String] {
    text.matches(of: /<b>(.*?)<\/b>/).flatMap { found in
      found.1.replacing(/<[^>]+>/, with: "").replacing("&gt;", with: ">")
        .replacing("&amp;", with: "&").split(separator: " > ").map(String.init)
    }
  }

  static func values(in node: Any?) -> [String] {
    guard let node = node as? [String: Any] else { return [] }
    return node.flatMap { key, inner in
      key == "stringUnit"
        ? [(inner as? [String: Any])?["value"] as? String].compactMap { $0 }
        : values(in: inner)
    }
  }

  @Test func everyBoldLabelOfATranslationIsInTheTableOfTexts() throws {
    let (english, others) = try Self.texts()
    let data = try Data(contentsOf: Self.app.appending(path: "Localizable.xcstrings"))
    let table = try #require(
      (JSONSerialization.jsonObject(with: data) as? [String: Any])?["strings"] as? [String: Any])
    let marker = /%(\d+\$)?(@|l*[dfu]|s)/
    let plain = { (text: String) in text.replacing(/\s?…$/, with: "") }
    for (code, text) in others {
      let said = table.mapValues {
        Self.values(in: (($0 as? [String: Any])?["localizations"] as? [String: Any])?[code])
          .map(plain)
      }
      let patterns = try said.filter { $0.key.contains("%") }.compactMap { key, values in
        let pieces = plain(key).split(separator: marker, omittingEmptySubsequences: false)
        let letters = pieces.joined().count(where: \.isLetter)
        return letters < 2
          ? nil
          : (
            try NSRegularExpression(
              pattern: "^"
                + pieces.map { NSRegularExpression.escapedPattern(for: String($0)) }
                .joined(separator: "(.+?)") + "$"), values, letters < 3
          )
      }
      func wanted(_ label: String, inner: Bool = false) -> [String] {
        var found = [label, label + "…", label + " …"].flatMap { said[$0] ?? [] }
        for (pattern, values, onlyInside) in patterns where inner || !onlyInside {
          guard
            let match = pattern.firstMatch(
              in: label, range: NSRange(label.startIndex..., in: label))
          else { continue }
          let given = (1..<match.numberOfRanges).compactMap {
            Range(match.range(at: $0), in: label).map { String(label[$0]) }
          }
          for parts in inner ? [given] : [given, given.map { wanted($0, inner: true).first ?? $0 }]
          {
            for value in values {
              var next = 0
              found.append(
                value.replacing(marker) { one in
                  let at = one.1.flatMap { Int($0.dropLast()) }.map { $0 - 1 } ?? next
                  next += 1
                  return at < parts.count ? parts[at] : ""
                })
            }
          }
        }
        return found
      }
      let lines = { (text: String) in text.split(separator: "\n", omittingEmptySubsequences: false)
      }
      for (number, (theirs, ours)) in zip(lines(text), lines(english)).enumerated() {
        let labels = Self.labels(of: String(theirs)).flatMap { [$0, plain($0)] }
        for label in Self.labels(of: String(ours))
        where Self.notInTheCode[label] != [] && Self.asMacOSShowsIt[code]?.contains(label) != true {
          let fitting = wanted(label) + wanted(plain(label))
          #expect(
            fitting.isEmpty || fitting.contains(where: labels.contains),
            "\(code), line \(number + 1): \(label) is \(fitting) in the table, the line has \(labels)"
          )
        }
      }
    }
  }
}
