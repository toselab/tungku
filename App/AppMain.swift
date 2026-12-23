import Core
import SwiftUI
import UserNotifications

@main enum Main {
  static func main() {
    if CommandLine.arguments.contains("-command") {
      let words = CommandLine.arguments.drop { $0 != "-command" }.dropFirst()
      exit(Wording.$isPlain.withValue(true) { CommandLineTool.run(Array(words)) })
    }
    let language = AppModel.languageAtOpen
    if !language.isEmpty {
      var given = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
      given["AppleLanguages"] = [language]
      if Locale.Language(identifier: language).characterDirection == .rightToLeft {
        given["AppleTextDirection"] = true
        given["NSForceRightToLeftWritingDirection"] = true
      }
      UserDefaults.standard.setVolatileDomain(given, forName: UserDefaults.argumentDomain)
    }
    guard AppModel.locations(in: AppModel.settings).claim() else {
      NSRunningApplication
        .runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
        .first { $0 != .current }?.activate()
      exit(0)
    }
    AppMain.main()
  }
}

struct AppMain: App {
  @NSApplicationDelegateAdaptor private var delegate: AppDelegate
  @AppStorage("showsInMenuBar", store: AppModel.settings) private var showsInMenuBar = true

  var body: some Scene {
    Window(appName, id: "main") {
      MainView(model: delegate.model)
        .frame(minWidth: 760, minHeight: 480)
    }
    .commands {
      CommandGroup(replacing: .appInfo) {
        AboutButton()
        UpdatesButton()
        CheckSetupButton(model: delegate.model)
        WindowOpener(model: delegate.model)
      }
      CommandGroup(replacing: .help) {
        Button("\(appName) Help") { delegate.model.openGuide() }.keyboardShortcut("?")
        Divider()
        LicenceButtons()
      }
      CommandGroup(replacing: .newItem) {
        Button("New Site…") {
          delegate.model.isAddingSite = true
        }
        .keyboardShortcut("n")
        .disabled(delegate.model.webService == nil)
        Button("Add Service…") {
          delegate.model.adding = .service
        }
        Button("Add Language…") {
          delegate.model.adding = .language
        }
      }
      CommandMenu("Site") { SiteCommands(model: delegate.model) }
      CommandMenu("Service") {
        let service = delegate.model.selectedService
        Button(service?.isRunning == true ? "Stop" : "Start") {
          Task { await service?.toggle() }
        }
        .disabled(service == nil || service?.isChanging == true)
      }
    }
    .defaultSize(width: 1060, height: 760)
    .defaultLaunchBehavior(runsTests ? .suppressed : .automatic)
    Settings {
      SettingsView(model: delegate.model)
    }
    MenuBarExtra(
      delegate.model.menuBarTitle, image: delegate.model.menuBarImage,
      isInserted: runsTests ? .constant(false) : $showsInMenuBar
    ) {
      MenuBarMenu(model: delegate.model)
    }
  }
}

struct SiteCommands: View {
  let model: AppModel

  var body: some View {
    let site = model.selectedSite
    if let site {
      SiteStartButton(model: model, site: site)
    } else {
      Button("Start") {}.disabled(true)
    }
    Button("Open in Browser") {
      if let site { Task { await model.open(site) } }
    }
    .keyboardShortcut("o")
    .disabled(site == nil || site?.problem != nil)
    Button("Open in \(OpenIn.editor.map(OpenIn.name) ?? localized("Editor"))") {
      if let site, let editor = OpenIn.editor { OpenIn.open(site.folder, with: editor) }
    }
    .disabled(site == nil || OpenIn.editor == nil)
    Button("Open in \(OpenIn.terminal.map(OpenIn.name) ?? localized("Terminal"))") {
      if let site, let terminal = OpenIn.terminal { OpenIn.open(site.folder, with: terminal) }
    }
    .disabled(site == nil || OpenIn.terminal == nil)
    Button("Show in Finder") {
      if let site { NSWorkspace.shared.activateFileViewerSelecting([site.folder]) }
    }
    .disabled(site == nil)
    Divider()
    Button("Open Database") {
      Task { if let site { _ = await model.openDatabase(of: site) } }
    }
    .disabled(site?.database == nil)
    Button("Open Caught Mail") { Task { _ = await model.openMail() } }
      .disabled(!model.services.contains { $0.kind == .mailpit })
    Divider()
    Button("Remove Site…") { model.isRemovingSite = true }
      .disabled(site == nil)
  }
}

let appName = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "App"
let appVersion =
  Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""

// note: the app tests run inside the app; that copy shows no window, Dock icon or menu bar item,
// so it is not taken for a second running app.
let runsTests = UserDefaults.standard.bool(forKey: "runsTests")

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
  let model = AppModel()

  func applicationWillFinishLaunching(_ notification: Notification) {
    let showsInDock = AppModel.settings.object(forKey: "showsInDock") as? Bool ?? true
    if runsTests || !showsInDock { NSApp.setActivationPolicy(.accessory) }
    if !runsTests {
      Notices.start(delegate: self)
      ServiceModel.stayedStopped = Notices.stopped
      AppModel.tells = Notices.tell
      _ = Updates.controller
    }
    if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
      Task { await model.watch() }
    }
  }

  // note: a single Window scene quits the app when it closes unless this says no; the
  // services keep running until Quit.
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

  func applicationDidBecomeActive(_ notification: Notification) {
    model.applyEditedSettings()
  }

  // note: asks when the person quits (the app's own Quit, or the Dock's); a script's quit
  // and logging out do not wait for an answer.
  private var quitIsThePersons: Bool {
    guard let event = NSAppleEventManager.shared().currentAppleEvent else { return true }
    let sender = event.attributeDescriptor(forKeyword: AEKeyword(keySenderPIDAttr))?.int32Value
    return sender.flatMap(NSRunningApplication.init(processIdentifier:))?.bundleIdentifier
      == "com.apple.dock"
  }

  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    if model.isRemoved { return .terminateNow }
    let asks = AppModel.settings.object(forKey: "asksBeforeQuitting") as? Bool ?? true
    if asks, !runsTests, !model.quitsByCommand, quitIsThePersons {
      let alert = NSAlert()
      alert.messageText = localized("Quit \(appName)?")
      alert.informativeText =
        model.running.isEmpty
        ? localized("No service is running.")
        : localized(
          "Every site stops answering and the \(model.running.count) running services stop.")
      alert.addButton(withTitle: localized("Quit"))
      alert.addButton(withTitle: localized("Cancel"))
      alert.showsSuppressionButton = true
      guard alert.runModal() == .alertFirstButtonReturn else { return .terminateCancel }
      if alert.suppressionButton?.state == .on {
        AppModel.settings.set(false, forKey: "asksBeforeQuitting")
      }
    }
    Task {
      await model.stopAll()
      sender.reply(toApplicationShouldTerminate: true)
    }
    return .terminateLater
  }
}
