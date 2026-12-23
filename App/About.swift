import Core
import Sparkle
import SwiftUI

enum Legal {
  static let source = Bundle.main.object(forInfoDictionaryKey: "SourceAddress") as? String ?? ""
  static let support = Bundle.main.object(forInfoDictionaryKey: "SupportAddress") as? String ?? ""

  static var credits: NSAttributedString {
    let text =
      Bundle.main.url(forResource: "Credits", withExtension: "txt")
      .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
    let filled = text.replacing("{app}", with: appName).replacing("{source}", with: source)
    let read =
      (try? AttributedString(
        markdown: filled, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
      ?? AttributedString(filled)
    let made = NSMutableAttributedString(read)
    made.addAttributes(
      [.foregroundColor: NSColor.labelColor, .font: NSFont.systemFont(ofSize: 11)],
      range: NSRange(location: 0, length: made.length))
    return made
  }
}

struct AboutButton: View {
  var body: some View {
    Button("About \(appName)") {
      NSApp.orderFrontStandardAboutPanel(options: [.credits: Legal.credits])
      NSApp.activate()
    }
  }
}

struct AboutSettings: View {
  var body: some View {
    Form {
      LabeledContent(
        "Version",
        value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
          ?? "")
      link(localized("Support Development"), localized("Donate"), Legal.support)
      link(localized("Source Code"), localized("View on GitHub"), Legal.source)
    }
    .formStyle(.grouped)
  }

  @ViewBuilder private func link(_ title: String, _ button: String, _ address: String)
    -> some View
  {
    if let address = URL(string: address), address.scheme != nil {
      LabeledContent(title) {
        Button(button) { NSWorkspace.shared.open(address) }
      }
    }
  }
}

struct LicenceButtons: View {
  var body: some View {
    let licences = [
      (localized("Licence"), "COPYING"), (localized("Sparkle's Licence"), "SparkleLicence"),
    ]
    ForEach(licences, id: \.1) { text in
      Button(text.0) {
        Bundle.main.url(forResource: text.1, withExtension: "txt")
          .map { _ = NSWorkspace.shared.open($0) }
      }
    }
  }
}

// note: updates are checked only by the real app, and only once the key of the updates is in
// the product's settings; a copy with a data folder of its own checks when it is started with
// -checksForUpdates YES.
@MainActor enum Updates {
  static let controller: SPUStandardUpdaterController? = {
    let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? ""
    let isCopy = UserDefaults.standard.string(forKey: "dataRoot") != nil
    guard !key.isEmpty, !runsTests,
      !isCopy || UserDefaults.standard.bool(forKey: "checksForUpdates")
    else { return nil }
    return SPUStandardUpdaterController(
      startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
  }()
}

struct UpdatesButton: View {
  var body: some View {
    if let controller = Updates.controller {
      Button("Check for Updates…") { controller.checkForUpdates(nil) }
    }
  }
}
