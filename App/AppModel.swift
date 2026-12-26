import AppKit
import Core
import Foundation
import Network
import Observation
import os

struct ServiceOffer: Identifiable {
  let kind: ServiceKind
  let entry: CatalogEntry

  var id: String { entry.id }
  var title: String { "\(kind.name) \(kind.line(ofVersion: entry.version))" }
}

// note: a program of the Add sheets with its lines that are not installed, newest first, and
// the versions that are; `first` is the line the pop-up starts with.
struct ProgramOffer: Identifiable {
  let kind: ServiceKind
  let offers: [ServiceOffer]
  let installed: [String]
  let first: ServiceOffer?

  var id: String { kind.id }
}

enum SidebarSection: String, Hashable {
  case sites = "Sites"
  case services = "Services"
  case languages = "Languages"
  case tools = "Tools"

  var title: String {
    switch self {
    case .sites: localized("Sites")
    case .services: localized("Services")
    case .languages: localized("Languages")
    case .tools: localized("Tools")
    }
  }
}

enum Selection: Hashable {
  case home
  case section(SidebarSection)
  case site(String)
  case service(String)
  case logs
  case maintenance
  case language(String)
  case tool(String)
}

enum SiteOrigin: Equatable, Sendable {
  case git(String)
  case template(SiteTemplate, version: String?)
}

enum Adding: String, Identifiable {
  case service, language

  var id: String { rawValue }
}

struct LanguageRow: Identifiable {
  let kind: ServiceKind
  let version: String

  var line: String { kind.line(ofVersion: version) }
  var id: String { "\(kind.id)-\(line)" }
  var title: String { "\(kind.name) \(line)" }
  var fullTitle: String { "\(kind.name) \(version)" }
}

struct ProgramUpdate: Identifiable, Equatable {
  let kind: ServiceKind
  let installed: String
  let version: String
  let shown: Selection
  var adds: [String] = []

  var id: String { title }
  var title: String { "\(kind.name) \(version)" }
  var words: String {
    let base =
      version == installed
      ? localized("A newer build of version \(version) is available")
      : localized("Version \(version) is available")
    let names = adds.map { PHP.extensionNames[$0] ?? $0 }.formatted()
    return adds.isEmpty ? base : localized("\(base). It adds \(names)")
  }
}

struct ServiceStorage {
  let data: URL
  let dataBytes: Int
  let backups: URL
  let backupBytes: Int
  let lastBackup: Date?
}

struct StorageRow: Identifiable {
  let title: String
  let folder: URL
  let bytes: Int

  var id: String { title }
}

enum SettingsTab: Hashable {
  case network, storage
  case general, terminal, checkSetup, about
}

struct ToolRow: Identifiable {
  let kind: ServiceKind
  let service: ServiceModel?
  let isInstalled: Bool

  var id: String { kind.id }
  var selection: Selection { service.map { .service($0.id) } ?? .tool(kind.id) }
}

struct LogSource: Hashable, Identifiable {
  let title: String
  let file: URL

  var id: URL { file }
}

@MainActor @Observable final class AppModel {
  private(set) var services: [ServiceModel] = []
  private(set) var sites: [Site] = [] {
    didSet { siteMarks = Dictionary(uniqueKeysWithValues: sites.map { ($0.name, $0.mark) }) }
  }
  private(set) var siteMarks: [String: String] = [:]
  private(set) var phpLines: [String] = []
  private(set) var installing: Set<String> = []
  private(set) var downloads: [String: (received: Int64, of: Int64)] = [:]
  var installFailure: String?
  var siteFailure: String?
  var siteWork: String?
  private(set) var certificateIsTrusted = false
  private(set) var namesWithoutAnswer: Set<String> = []
  private(set) var setupChecks: [SetupCheck] = []
  var lastAsked: [String: Date] = [:]
  var noticePermission: NoticePermission?
  var wantedLog: URL?
  @ObservationIgnored var showWindow: (() -> Void)?
  private(set) var isCheckingSetup = false
  var selection: Selection? {
    didSet { if selection != oldValue { siteFailure = nil } }
  }
  private var lastSiteChange: Task<Void, Never>?
  private(set) var replacing: Set<String> = []
  private var lastSettingsStamp: [Date] = []
  var adding: Adding?
  var isAddingSite = false
  var isRemovingSite = false
  var settingsTab = SettingsTab.general
  private(set) var storage: [StorageRow] = []
  private(set) var removalFailure: String?
  private(set) var isRemoved = false
  var quitsByCommand = false
  var reopens: @MainActor () -> Void = {
    guard !runsTests else { return }
    let again = Process()
    again.executableURL = URL(filePath: "/bin/sh")
    again.arguments =
      [
        "-c",
        """
        while kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; do sleep 0.2; done
        exec /usr/bin/open -n "$0" --args "$@"
        """, Bundle.main.bundlePath,
      ] + CommandLine.arguments.dropFirst()
    try? again.run()
    NSApp.terminate(nil)
  }
  func reopen() {
    defaults.set(
      services.filter(\.isRunning).map(\.id) + startedSites.map { "site \($0)" },
      forKey: "ranBeforeReopening")
    quitsByCommand = true
    reopens()
  }
  var lastServiceCommand: Task<ControlReply, Never>?
  var stopsAsked: Set<String> = []
  var sharingInterface: String {
    didSet {
      defaults.set(sharingInterface, forKey: "sharingInterface")
      sharedInterface.withLock { [sharingInterface] in $0 = sharingInterface }
      Task { await web?.networkChanged() }
    }
  }
  var catchesMail: Bool {
    didSet {
      defaults.set(catchesMail, forKey: "catchesMail")
      refreshLinks()
    }
  }

  private(set) var httpsPort: Int
  private let sharedPHPOptions = OSAllocatedUnfairLock(initialState: PHPOptions())
  private let sharedInterface = OSAllocatedUnfairLock(initialState: "")
  private let sharedTools = OSAllocatedUnfairLock(initialState: [Site]())
  private(set) var toolNames: [String: [String]] = [:]
  private(set) var toolPrograms: [String: InstalledProgram] = [:]
  private(set) var toolFailure: String?
  var opensInPHPMyAdmin: Bool {
    didSet { defaults.set(opensInPHPMyAdmin, forKey: "opensInPHPMyAdmin") }
  }
  private(set) var usesTerminal = false
  private(set) var shellsInUse: Set<String> = []
  let otherShells: [Shell]
  private var controlServer: ControlServer?
  private(set) var terminalFailure: String?
  private let shellProfile: URL
  private let shellPath: @Sendable () -> String
  private(set) var phpVersions: [String: String] = [:]
  private(set) var nodeVersions: [String] = []
  private(set) var runtimeVersions: [(kind: ServiceKind, version: String)] = []
  var phpOptions: PHPOptions {
    didSet {
      guard phpOptions != oldValue else { return }
      sharedPHPOptions.withLock { [phpOptions] in $0 = phpOptions }
      defaults.set(try? JSONEncoder().encode(phpOptions), forKey: "phpOptions")
      refreshPHP()
      Task { try? await web?.apply() }
    }
  }
  let defaults: UserDefaults
  let locations: Locations
  let catalog: Catalog?
  var listAddress: URL?
  var listKey = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? ""
  var listChecked = Date.distantPast
  var listChanges = 0
  private(set) var web: WebServer?
  var startedSites: Set<String> = []
  var startingSites: Set<String> = []
  var heldSites: Set<String> = []
  var recordedRequests: [String: [RequestTrace]] = [:]
  var recordingLimit = Duration.seconds(600)
  @ObservationIgnored var recordingEnds: [String: Task<Void, Never>] = [:]
  var sleepAfter: TimeInterval = 30 * 60
  @ObservationIgnored var awakeSince: [String: Date] = [:]
  @ObservationIgnored var wakingSites: [String: Task<Bool, Never>] = [:]
  @ObservationIgnored private(set) var waker: Waker?
  @ObservationIgnored var allStop: Task<Void, Never>?
  @ObservationIgnored private var opening: Task<Void, Never>?
  var publicLinks: [String: PublicLinkState] = [:]
  var tunnelProgram = PublicLink.program()
  @ObservationIgnored var namedPorts:
    [String: (stamp: Date?, values: [String: String]?, ports: Set<Int>)] = [:]
  private var announced: [String: Announcement] = [:]
  static let kinds = [ServiceKind.apache] + ServiceKind.all + ServiceKind.tools
  static let webTools = [ServiceKind.adminer, .phpMyAdmin, .phpCacheAdmin]
  private static let extras =
    webTools + [.composer, .node, .nginx] + ServiceKind.runtimes.map(\.kind)
  private(set) var commandStates: [String: ServiceState] = [:]
  @ObservationIgnored private var commandsUpSince: [String: ContinuousClock.Instant] = [:]
  var worktreesSeen: [String] = []
  var agentHome = URL.homeDirectory
  var buildFiles: [BuildFiles] = []
  var caches: [Leftover] = []
  var removedSites: [RemovedRow] = []
  var isMeasuring = false
  var maintenanceFailure: String?
  var movesToTrash: (URL) throws -> Void = {
    try FileManager.default.trashItem(at: $0, resultingItemURL: nil)
  }
  var agentProgramFolders: [URL]?
  var developerTools: Bool?
  var asksPerson: @MainActor (_ question: String, _ detail: String, _ yes: String) async -> Bool =
    AppModel.ask
  var questionLimit = Duration.seconds(120)
  @ObservationIgnored var openQuestions: Set<String> = []
  @ObservationIgnored var openCalls: [String: OpenCall] = [:]
  @ObservationIgnored var imageFormats: [String: [String: [String: [String]]]] = [:]

  var selectedService: ServiceModel? {
    guard case .service(let id) = selection else { return nil }
    return services.first { $0.id == id }
  }

  var selectedSite: Site? {
    guard case .site(let name) = selection else { return nil }
    return sites.first { $0.name == name }
  }

  var webService: ServiceModel? { services.first { $0.kind == .apache } }

  var hasNginx: Bool { services.contains { $0.kind == .nginx } }

  func status(of command: SiteCommand, in site: Site) -> String {
    guard command.isOn else { return localized("Stopped") }
    return switch commandStates[WebServer.commandID(site, command)] {
    case .running: localized("Running")
    case .starting: localized("Starting…")
    case .exited(status: 0): localized("Ended by itself")
    case .exited: localized("Stopped unexpectedly")
    case .stopped, nil: localized("Starts with the site")
    }
  }

  static var tells: (@MainActor (Notice) -> Void)?

  func trouble(of command: SiteCommand, in site: Site) -> String {
    commandStates[WebServer.commandID(site, command)] == .exited(status: 0)
      ? localized("\(command.name) ended by itself")
      : localized("\(command.name) stopped unexpectedly")
  }

  // note: a site's command that is still stopped four seconds after it stopped by itself is
  // reported once, as a server is (ServiceModel).
  private func note(_ state: ServiceState, ofCommand id: String) {
    let wasUp = commandStates[id]?.isUp == true
    if state.isUp, !wasUp { commandsUpSince[id] = .now }
    let ran = wasUp && commandsUpSince[id].map { .now - $0 >= Notice.aWhile } == true
    commandStates[id] = state
    guard case .exited = state else { return }
    Task { [weak self] in
      try? await Task.sleep(for: .seconds(4))
      guard let self, case .exited = self.commandStates[id] else { return }
      for site in self.sites {
        for command in site.commands ?? [] where WebServer.commandID(site, command) == id {
          Self.tells?(
            .ended(
              Wording.$isPlain.withValue(false) { localized("\(command.name) of \(site.label)") },
              id: "command \(id)", ran: ran, cleanly: state == .exited(status: 0),
              log: self.locations.logs.appending(path: "\(id).log"), site: site.name))
        }
      }
    }
  }

  var wordPressCopyName: String { "wp-config.php.before-\(appName.lowercased())" }

  func wordPressDatabase(of site: Site) -> (name: String, user: String, port: Int)? {
    guard let link = site.database, let server = services.first(where: { $0.id == link.server }),
      FileManager.default.fileExists(atPath: site.folder.appending(path: "wp-config.php").path)
    else { return nil }
    return (link.name, server.kind.user ?? "", server.port)
  }

  func writeWordPressConfig(of site: Site) {
    guard let database = wordPressDatabase(of: site) else { return }
    do {
      try SiteSource.setDatabase(
        database, inWordPressAt: site.folder, copyNamed: wordPressCopyName)
    } catch {
      siteFailure = localized("wp-config.php was not changed: \(error.localizedDescription)")
    }
  }

  static let scheduler = SiteCommand(name: "Scheduler", command: "php artisan schedule:work")

  // note: nil when a command of the site, switched on or off, already runs a queue.
  func queueWorker(for site: Site) -> SiteCommand? {
    let words = ["artisan horizon", "queue:work", "queue:listen"]
    guard !(site.commands ?? []).contains(where: { words.contains(where: $0.command.contains) })
    else { return nil }
    let composer = (try? Data(contentsOf: site.folder.appending(path: "composer.json"))).flatMap {
      try? JSONSerialization.jsonObject(with: $0) as? [String: Any]
    }
    let hasHorizon =
      ["require", "require-dev"].contains {
        (composer?[$0] as? [String: Any])?["laravel/horizon"] != nil
      }
      || FileManager.default.fileExists(
        atPath: site.folder.appending(path: "vendor/laravel/horizon").path)
    return hasHorizon
      ? SiteCommand(name: "Horizon", command: "php artisan horizon")
      : SiteCommand(name: "Queue worker", command: "php artisan queue:work")
  }

  // note: read from the three files Laravel keeps a schedule in; one that a package or a class
  // of the project's own defines elsewhere is not seen.
  func definesSchedule(_ site: Site) -> Bool {
    [
      ("routes/console.php", "Schedule::"), ("bootstrap/app.php", "withSchedule"),
      ("app/Console/Kernel.php", "$schedule->"),
    ].contains { file, word in
      let text = try? String(contentsOf: site.folder.appending(path: file), encoding: .utf8)
      return text?.replacing(/\/\*[\s\S]*?\*\/|(^|\s)(\/\/|#[^\[]).*/, with: "").contains(word)
        == true
    }
  }

  func note(onSuggested command: SiteCommand) -> String? {
    switch command.command {
    case "php artisan queue:work":
      localized("Add the project's own queue names, if it has any: --queue=high,default")
    case Self.scheduler.command:
      localized("Starts the project's scheduled tasks on this Mac")
    default: nil
    }
  }

  func suggestedCommands(for site: Site) -> [SiteCommand] {
    let files = FileManager.default
    let schedule = definesSchedule(site) ? Self.scheduler : nil
    let ofLaravel = [queueWorker(for: site), schedule].compactMap(\.self).map { ("artisan", $0) }
    let known = [
      (
        "bin/console",
        SiteCommand(name: "Messenger worker", command: "php bin/console messenger:consume")
      ),
      ("package.json", SiteCommand(name: "Front-end build", command: "npm run dev")),
    ]
    let taken = Set((site.commands ?? []).map(\.slug))
    return (ofLaravel + known).filter { file, command in
      files.fileExists(atPath: site.folder.appending(path: file).path)
        && !taken.contains(command.slug)
    }.map(\.1)
  }

  var running: [ServiceModel] { services.filter(\.isRunning) }

  var servers: [ServiceModel] { services.filter { !ServiceKind.tools.contains($0.kind) } }

  var toolRows: [ToolRow] {
    (Self.webTools + ServiceKind.tools).map { kind in
      let service = services.first { $0.kind == kind }
      return ToolRow(
        kind: kind, service: service, isInstalled: service != nil || toolPrograms[kind.id] != nil)
    }
  }

  // note: offers the newest version of each line that is not installed; moving an installed
  // line to a newer version (stop, install, start) comes with the Version row of each page.
  var listed: [ServiceOffer] {
    _ = listChanges
    return catalog.map(Self.listed) ?? []
  }

  static func listed(in catalog: Catalog) -> [ServiceOffer] {
    let entries = catalog.entries()
    return (kinds + [.nginx, .php] + extras.filter { $0 != .nginx }).flatMap { kind in
      kind.newestOfEachLine(entries).map { ServiceOffer(kind: kind, entry: $0) }
    }
  }

  static func catalogFolder(in defaults: UserDefaults, _ locations: Locations) -> URL {
    defaults.string(forKey: "catalogFolder").map { URL(filePath: $0) }
      ?? locations.root.appending(path: "list")
  }

  var offers: [ServiceOffer] {
    let have =
      installedPrograms
      + ServiceKind.nginx.installed(in: locations).map { (ServiceKind.nginx, $0.version) }
    return listed.filter { offer in
      !have.contains {
        $0.kind == offer.kind && $0.kind.isSameLine($0.version, offer.entry.version)
      }
    }
  }

  func offers(for adding: Adding) -> [ServiceOffer] {
    offers.filter { belongs($0.kind, to: adding) }
  }

  private func belongs(_ kind: ServiceKind, to adding: Adding) -> Bool {
    switch kind.category {
    case .language: adding == .language
    case .tool: adding == .language && kind == .composer
    case .cache, .database, .store, .webServer: adding == .service
    }
  }

  func programs(for adding: Adding) -> [ProgramOffer] {
    let (offers, have) = (offers, installedPrograms)
    var seen: Set<String> = []
    return listed.map(\.kind).filter { belongs($0, to: adding) && seen.insert($0.id).inserted }
      .map { kind in
        let open = offers.filter { $0.kind == kind }
        return ProgramOffer(
          kind: kind, offers: open,
          installed: have.filter { $0.kind == kind }.map(\.version)
            .sorted { $0.compare($1, options: .numeric) == .orderedDescending },
          first: open.first(where: isFirstChoice) ?? open.first)
      }
  }

  func isFirstChoice(_ offer: ServiceOffer) -> Bool {
    offer.kind == .mysql
      ? offer.kind.line(ofVersion: offer.entry.version) == "8.4" : extensionNote(of: offer) == nil
  }

  var languageRows: [LanguageRow] {
    phpLines.map { LanguageRow(kind: .php, version: phpVersions[$0] ?? $0) }
      + nodeVersions.map { LanguageRow(kind: .node, version: $0) }
      + runtimeVersions.map { LanguageRow(kind: $0.kind, version: $0.version) }
  }

  var isEmpty: Bool { services.isEmpty && sites.isEmpty && phpLines.isEmpty }

  var startsAtOpen: [ServiceModel] {
    services.filter { defaults.bool(forKey: $0.startsAtOpenKey) }
  }

  var hasCatalog: Bool {
    catalog.map { FileManager.default.fileExists(atPath: $0.folder.path) } ?? false
  }

  var basics: [ServiceOffer] {
    let php = offers.filter { $0.kind == .php }
    let whole = php.first(where: isFirstChoice) ?? php.first
    return firstOffers { offer in
      ["httpd", "composer", "node", "valkey", "adminer", "mailpit"].contains(offer.kind.id)
        || offer.id == whole?.id
        || (offer.kind == .mysql && isFirstChoice(offer))
    }
  }

  var moreToStartWith: [ServiceOffer] {
    firstOffers { ["postgresql", "nginx", "phpmyadmin", "python", "uv"].contains($0.kind.id) }
  }

  private func firstOffers(_ fits: (ServiceOffer) -> Bool) -> [ServiceOffer] {
    var chosen = Set(
      services.map(\.kind.id) + (phpLines.isEmpty ? [] : ["php"])
        + Self.extras.filter { !$0.installed(in: locations).isEmpty }.map(\.id))
    return offers.filter { fits($0) && chosen.insert($0.kind.id).inserted }
  }

  func installBasics() async { await install(basics) }

  func install(_ offers: [ServiceOffer]) async {
    for offer in offers { await install(offer) }
  }

  static let languageAtOpen = settings.string(forKey: "language") ?? ""
  nonisolated static let languages = [
    (code: "en", name: "English"), (code: "ar", name: "العربية"), (code: "bn", name: "বাংলা"),
    (code: "zh-Hans", name: "简体中文"), (code: "tr", name: "Türkçe"),
    (code: "id", name: "Bahasa Indonesia"),
  ]

  static let settings =
    UserDefaults.standard.string(forKey: "dataRoot").flatMap {
      let folder = URL(filePath: $0).lastPathComponent
      return UserDefaults(
        suiteName: "\(Bundle.main.bundleIdentifier ?? appName).development.\(folder)")
    } ?? .standard

  init(
    defaults: UserDefaults = AppModel.settings, dataRoot: URL? = nil, catalogFolder: URL? = nil,
    shellProfile: URL = ShellProfile.file,
    otherShells: [Shell] = ShellProfile.others(appName: appName),
    shellPath: @escaping @Sendable () -> String = Setup.shellPath
  ) {
    self.defaults = defaults
    self.shellProfile = shellProfile
    self.otherShells = otherShells
    self.shellPath = shellPath
    opensInPHPMyAdmin = defaults.bool(forKey: "opensInPHPMyAdmin")
    let interface = defaults.string(forKey: "sharingInterface") ?? ""
    sharingInterface = interface
    sharedInterface.withLock { $0 = interface }
    catchesMail = defaults.object(forKey: "catchesMail") as? Bool ?? true
    let catalogFolder =
      catalogFolder ?? defaults.string(forKey: "catalogFolder").map { URL(filePath: $0) }
    if let catalogFolder { defaults.set(catalogFolder.path, forKey: "catalogFolder") }
    locations = Self.locations(in: defaults, dataRoot: dataRoot)
    locations.keepProgramsOutOfBackups()
    let options =
      defaults.data(forKey: "phpOptions")
      .flatMap { try? JSONDecoder().decode(PHPOptions.self, from: $0) } ?? PHPOptions()
    phpOptions = options
    sharedPHPOptions.withLock { $0 = options }
    if let minutes = defaults.object(forKey: "sleepAfterMinutes") as? Double {
      sleepAfter = minutes * 60
    }
    catalog = Catalog(folder: Self.catalogFolder(in: defaults, locations))
    listAddress =
      catalogFolder == nil
      ? (Bundle.main.object(forInfoDictionaryKey: "ProgramsList") as? String)
        .flatMap(URL.init(string:)) : nil
    httpsPort = ServiceKind.port(named: "httpsPort", in: defaults, default: 443)
    for kind in Self.webTools {
      toolNames[kind.id] = defaults.stringArray(forKey: "\(kind.id)Names") ?? []
    }
    let earlierMeilisearch = Meilisearch.moveToOneLine(in: locations, defaults: defaults)
    for kind in Self.kinds {
      for program in kind.installed(in: locations) { add(kind, program) }
    }
    refreshPHP()
    usesTerminal = ShellProfile.has(terminalLines, in: shellProfile)
    refreshShells()
    controlServer = try? ControlServer(socket: Control.socket(in: locations)) {
      [weak self] request in
      await self?.answer(request) ?? ControlReply(status: 69, text: "\(appName) is quitting.")
    }
    sites = web?.store.all() ?? []
    lastSettingsStamp = extraSettingsStamp
    certificateIsTrusted = web?.authority.isTrusted ?? false
    selection = .home
    keepHouse()
    writeStartPage()
    giveSitesTheirStartSwitch()
    if let earlierMeilisearch {
      renameUse(earlierMeilisearch, to: "\(ServiceKind.meilisearch.id)-1")
    }
    followUsesOfOneLine()
    let ran = Set(defaults.stringArray(forKey: "ranBeforeReopening") ?? [])
    defaults.removeObject(forKey: "ranBeforeReopening")
    let atOpen = services.filter {
      defaults.bool(forKey: $0.startsAtOpenKey) || ($0.kind == .apache && !sites.isEmpty)
        || ran.contains($0.id)
    }
    let sitesAtOpen = sites.filter { $0.startsAtOpen == true || ran.contains("site \($0.name)") }
    startedSites = Set(
      (sitesAtOpen + sites.filter { needsOnly(atOpen, $0) }).map(\.name))
    try? FileManager.default.removeItem(at: traceFolder)
    opening = Task {
      if let tunnelProgram { await PublicLink.stopLeftovers(of: tunnelProgram, in: locations) }
      await web?.start(onlySitesNamed: startedSites)
      let starts = atOpen.map { service in Task { await service.toggle() } }
      for site in sitesAtOpen { Task { await start(site) } }
      for start in starts { await start.value }
    }
  }

  nonisolated static func locations(in defaults: UserDefaults, dataRoot: URL? = nil) -> Locations {
    (dataRoot ?? defaults.string(forKey: "dataRoot").map { URL(filePath: $0) })
      .map { Locations(root: $0) }
      ?? Locations(
        root: .applicationSupportDirectory.appending(path: appName),
        logs: .libraryDirectory.appending(path: "Logs/\(appName)"))
  }

  func checkSetup() async {
    isCheckingSetup = true
    defer { isCheckingSetup = false }
    let (http, https) = (webService?.port ?? ServiceKind.apache.port(in: defaults), httpsPort)
    if !runsTests { await refreshNoticePermission() }
    setupChecks =
      await Task.detached { [locations, shellPath] in
        Setup.checks(
          locations: locations, httpPort: http, httpsPort: https, appName: appName,
          path: shellPath(), place: Bundle.main.bundlePath)
      }.value + [noticePermission.map(Notices.check)].compactMap(\.self)
  }

  func companion(of offer: ServiceOffer) -> ServiceOffer? {
    offer.kind == .elixir && ServiceKind.erlang.installed(in: locations).isEmpty
      ? offers.first { $0.kind == .erlang } : nil
  }

  private func hears(_ id: String) -> @Sendable (Int64, Int64) -> Void {
    { received, of in
      Task { @MainActor in
        if self.installing.contains(id) { self.downloads[id] = (received, of) }
      }
    }
  }

  func install(_ offer: ServiceOffer) async {
    if let companion = companion(of: offer) { await install(companion) }
    guard let catalog, !installing.contains(offer.id) else { return }
    installing.insert(offer.id)
    defer { (_, downloads[offer.id]) = (installing.remove(offer.id), nil) }
    do {
      let download = Task.detached { [locations, hears = hears(offer.id)] in
        try await catalog.install(offer.entry, into: locations, told: hears)
      }
      Caller.call?.ends(download)
      let program = try await download.value
      installFailure = nil
      if Self.kinds.contains(offer.kind) {
        givePort(to: program, of: offer.kind)
        add(offer.kind, program)
        selection = .service(offer.kind.instance(program))
        if offer.kind == .mailpit, let service = selectedService {
          defaults.set(true, forKey: service.startsAtOpenKey)
        }
      }
      if offer.kind == .nginx, let webService {
        _ = await replace(webService, with: webService.program)
        selection = .service(offer.kind.instance(program))
      }
      refreshPHP()
      try? await web?.apply()
      if Self.webTools.contains(offer.kind) { selection = .tool(offer.kind.id) }
      if let line = phpLines.first, offer.kind == .composer { selection = .language("php-\(line)") }
      if offer.kind.category == .language {
        selection = .language("\(offer.kind.id)-\(offer.kind.line(ofVersion: program.version))")
      }
    } catch {
      installFailure = error.localizedDescription
    }
  }

  func clearSiteFailure() { siteFailure = nil }

  func extensions(ofPHP line: String) -> [String] {
    PHP.lines(in: locations)[line].map(PHP.switchable) ?? []
  }

  func extensionNote(of offer: ServiceOffer) -> String? {
    offer.kind == .php
      ? PHP.extensionNote(
        line: offer.kind.line(ofVersion: offer.entry.version),
        extensions: offer.entry.extensions ?? [:]) : nil
  }

  func extensionNote(ofPHP line: String) -> String? {
    PHP.lines(in: locations)[line].flatMap {
      PHP.extensionNote(line: line, extensions: PHP.extensions(of: $0))
    }
  }

  func extraSettings(ofPHP line: String) -> URL {
    let file = PHP.extraSettings(of: line, in: locations)
    if !FileManager.default.fileExists(atPath: file.path) {
      try? FileManager.default.createDirectory(
        at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
      try? Data(
        "; Your own settings for PHP \(line). They come last, so they win.\n; memory_limit = 1G\n"
          .utf8
      ).write(to: file)
    }
    return file
  }

  private var extraSettingsStamp: [Date] {
    phpLines.map { Self.changed(PHP.extraSettings(of: $0, in: locations)) }
  }

  static func changed(_ file: URL) -> Date {
    (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
      ?? .distantPast
  }

  func extraSettings(of service: ServiceModel) -> URL? {
    guard let file = service.kind.extraSettings(of: service.program, in: locations) else {
      return nil
    }
    if !FileManager.default.fileExists(atPath: file.path) {
      try? FileManager.default.createDirectory(
        at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
      try? Data(
        ("# Your own settings for \(service.title). The server reads them when it starts.\n"
          + "[mysqld]\n# innodb_buffer_pool_size = 2G\n").utf8
      ).write(to: file)
      service.ownSettingsRead = Self.changed(file)
    }
    return file
  }

  func applyEditedSettings() {
    Task { await applyEditedServerSettings() }
    applyEditedPHPSettings()
  }

  func applyEditedPHPSettings() {
    let stamp = extraSettingsStamp
    guard stamp != lastSettingsStamp else { return }
    lastSettingsStamp = stamp
    refreshPHP()
    Task { try? await web?.apply() }
  }

  // note: every start reads the server's own file, so only one that runs with an earlier
  // state of it (written, changed or removed since) is replaced, which restarts it.
  func applyEditedServerSettings() async {
    for service in services where service.isRunning {
      guard let file = service.ownSettings, Self.changed(file) != service.ownSettingsRead else {
        continue
      }
      _ = await replace(service, with: service.program)
    }
  }

  var composerVersion: String? { ServiceKind.composer.installed(in: locations).first?.version }

  func webTool(_ kind: ServiceKind) -> Site? {
    guard let program = toolPrograms[kind.id], let line = PHP.toolLine(in: locations) else {
      return nil
    }
    var site = Site(
      name: kind.id,
      folder: kind == .adminer ? ServiceKind.adminerPages(in: locations) : program.directory,
      extraNames: toolNames[kind.id] ?? [], php: line)
    if kind == .phpCacheAdmin {
      site.environment = ServiceKind.cacheAdminSettings(
        services.map { ($0.kind, $0.title, $0.port) }, names: site.names, in: locations)
    }
    return site
  }

  func tool(of service: ServiceModel) -> Site? {
    service.kind.pagePort(forPort: service.port).map {
      Site(name: service.kind.id, folder: service.program.directory, proxy: $0)
    }
  }

  private var tools: [Site] {
    Self.webTools.compactMap(webTool) + services.compactMap(tool) + [startSite]
  }

  private var mysqlServers: [ServiceModel] {
    services.filter { $0.kind == .mysql || $0.kind == .mariadb }
  }

  var canOpenPHPMyAdmin: Bool { mysqlServers.contains(where: \.isRunning) }

  func isUp(_ service: ServiceModel, tries: Int = 200) async -> Bool {
    if !service.isRunning { await service.toggle() }
    for _ in 0..<tries {
      if !service.isChanging { guard case .starting = service.state else { break } }
      try? await Task.sleep(for: .milliseconds(50))
    }
    if case .running = service.state { return true }
    return false
  }

  func page(of service: ServiceModel) async -> URL? {
    guard let tool = tool(of: service), let port = tool.proxy, await isUp(service) else {
      return nil
    }
    if let webService, await isUp(webService) { return address(of: tool) }
    return URL(string: "http://127.0.0.1:\(port)")
  }

  private func usesPHPMyAdmin(for service: ServiceModel) -> Bool {
    mysqlServers.contains { $0 === service } && toolPrograms["phpmyadmin"] != nil
      && (opensInPHPMyAdmin || toolPrograms["adminer"] == nil)
  }

  func databaseTool(for service: ServiceModel) -> String? {
    guard service.database?.isSQL == true else { return nil }
    if service.kind == .postgresql, services.contains(where: { $0.kind == .pgweb }) {
      return "pgweb"
    }
    return usesPHPMyAdmin(for: service)
      ? "phpMyAdmin" : toolPrograms["adminer"].map { _ in "Adminer" }
  }

  func databaseLink(for service: ServiceModel, database: String? = nil) async -> URL? {
    guard service.kind == .postgresql, let pgweb = services.first(where: { $0.kind == .pgweb })
    else {
      return usesPHPMyAdmin(for: service)
        ? await phpMyAdminLink(for: service, database: database)
        : await adminerLink(for: service, database: database)
    }
    guard let page = await page(of: pgweb),
      let connect = URL(string: "http://127.0.0.1:\(pgweb.port)/api/connect")
    else { return nil }
    let session = UUID().uuidString
    var form = URLComponents()
    form.queryItems = [
      URLQueryItem(
        name: "url", value: ServiceKind.pgwebConnection(port: service.port, database: database))
    ]
    var request = URLRequest(url: connect)
    request.httpMethod = "POST"
    request.setValue(session, forHTTPHeaderField: "x-session-id")
    request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
    request.httpBody = form.percentEncodedQuery.map { Data($0.utf8) }
    guard let (_, response) = try? await URLSession.shared.data(for: request),
      (response as? HTTPURLResponse)?.statusCode == 200
    else { return nil }
    return URL(string: "\(page.absoluteString)/?session=\(session)")
  }

  func caughtMail(of service: ServiceModel) async -> String? {
    struct Counts: Decodable { let total, unread: Int }
    let page = ServiceKind.mailPagePort(forSMTP: service.port)
    guard service.isRunning,
      let list = URL(string: "http://127.0.0.1:\(page)/api/v1/messages?limit=1"),
      let (data, _) = try? await URLSession.shared.data(from: list),
      let counts = try? JSONDecoder().decode(Counts.self, from: data)
    else { return nil }
    return localized("\(counts.total) caught, \(counts.unread) new")
  }

  func setNames(_ names: [String], of kind: ServiceKind) async {
    let wanted = Site(name: kind.id, folder: locations.programs, extraNames: names)
    let clash = await web?.refusal(of: wanted, isTool: true)
    if let problem = wanted.problem ?? clash {
      toolFailure = problem
      return
    }
    toolNames[kind.id] = names
    defaults.set(names, forKey: "\(kind.id)Names")
    sharedTools.withLock { [tools] in $0 = tools }
    do {
      try await web?.apply()
      toolFailure = nil
    } catch {
      toolFailure = error.localizedDescription
    }
  }

  func address(ofTool kind: ServiceKind) async -> URL? {
    guard let tool = webTool(kind), let webService, await isUp(webService) else { return nil }
    return address(of: tool)
  }

  func adminerLink(for service: ServiceModel, database: String? = nil) async -> URL? {
    guard let address = await address(ofTool: .adminer) else { return nil }
    return service.kind.adminerURL(
      at: address.absoluteString, program: service.program, database: database)
  }

  func phpMyAdminLink(for service: ServiceModel? = nil, database: String? = nil) async -> URL? {
    let servers = mysqlServers
    guard let chosen = service ?? servers.first(where: \.isRunning),
      let index = servers.firstIndex(where: { $0 === chosen }),
      let address = await address(ofTool: .phpMyAdmin)
    else { return nil }
    return ServiceKind.phpMyAdminURL(
      at: address.absoluteString, server: index + 1, database: database)
  }

  var databaseServers: [ServiceModel] { services.filter { $0.database?.isSQL == true } }

  var backedUpServers: [ServiceModel] { services.filter { $0.database != nil } }

  func nextAppPort() -> Int {
    let taken = Set(sites.compactMap(\.proxy))
    return (4100..<4200).first { !taken.contains($0) && !somethingListens(on: $0) } ?? 4100
  }

  // note: what a template needs and this Mac lacks: the offers that are installed first, and
  // the names of those the list of programs does not hold.
  func needs(of template: SiteTemplate) -> (offers: [ServiceOffer], missing: [String]) {
    var needs: (offers: [ServiceOffer], missing: [String]) = ([], [])
    for id in template.needs {
      let kind = id == "php" ? ServiceKind.php : Self.extras.first { $0.id == id }
      let lines = id == "php" ? phpLines.count : kind?.installed(in: locations).count ?? 0
      guard lines == 0 else { continue }
      let offered = offers.filter { $0.kind.id == id }
      if let offer = offered.first(where: { extensionNote(of: $0) == nil }) ?? offered.first {
        needs.offers.append(offer)
      } else {
        needs.missing.append(kind?.name ?? id)
      }
    }
    return needs
  }

  func addSite(
    _ site: Site, newDatabaseOn server: ServiceModel?, writingEnv: Bool
  ) async -> Bool {
    guard await addSite(site, newDatabaseOn: server) else { return false }
    guard writingEnv, let saved = sites.first(where: { $0.name == site.name }) else { return true }
    do {
      try Connections.write(
        connectionLines(for: saved), toEnvOf: saved.folder, copyNamed: envCopyName)
    } catch {
      siteFailure = localized(
        "The site is added, but its .env was not written: \(error.localizedDescription)")
    }
    return true
  }

  func addSite(_ site: Site, newDatabaseOn server: ServiceModel?) async -> Bool {
    guard let server else { return await addSite(site) }
    guard site.problem == nil, await web?.refusal(of: site) == nil else {
      return await addSite(site)
    }
    guard await isUp(server) else {
      siteFailure = localized("\(server.title) did not start, so the database was not made.")
      return false
    }
    let name = Connections.databaseName(for: site.name)
    await server.refreshDatabases()
    if !server.databases.contains(name) { await server.createDatabase(name) }
    if let failure = server.databaseFailure {
      siteFailure = failure
      return false
    }
    var site = site
    site.database = SiteDatabase(server: server.id, name: name)
    return await addSite(site)
  }

  func createSite(
    named name: String, from origin: SiteOrigin, in parent: URL, php: String?, server: String?,
    newDatabaseOn database: ServiceModel?
  ) async -> Bool {
    let folder = parent.appending(path: name)
    if let problem = Site(name: name, folder: URL(filePath: "/")).problem {
      siteFailure = problem
      return false
    }
    guard !sites.contains(where: { $0.name == name }) else {
      siteFailure = localized("A site named \(name) already exists.")
      return false
    }
    defer { siteWork = nil }
    if case .template(let template, _) = origin {
      let needs = needs(of: template)
      guard needs.missing.isEmpty else {
        siteFailure = localized(
          """
          \(template.title) needs \(needs.missing.formatted()), which is not on the list \
          of programs right now.
          """)
        return false
      }
      for offer in needs.offers {
        siteWork = localized("Installing \(offer.title)…")
        await install(offer)
        if let installFailure {
          siteFailure = installFailure
          return false
        }
      }
    }
    siteWork =
      switch origin {
      case .git: localized("Cloning…")
      case .template(let template, _):
        localized("Making the \(template.title) site; this can take a minute…")
      }
    do {
      let postgreSQL = database.flatMap {
        $0.kind == .postgresql
          ? (name: Connections.databaseName(for: name), user: $0.kind.user ?? "", port: $0.port)
          : nil
      }
      try await Task.detached { [launcherFolder] in
        switch origin {
        case .git(let address): try SiteSource.clone(address, into: folder)
        case .template(let template, let version):
          try SiteSource.create(
            template, version: version, php: php, in: folder, launchers: launcherFolder,
            postgreSQL: template.takesPostgreSQL ? postgreSQL : nil)
        }
      }.value
    } catch {
      siteFailure = String(error.localizedDescription.suffix(400))
      return false
    }
    var site = suggestion(for: folder)
    site.name = name
    if case .template(let template, _) = origin {
      (site.webRoot, site.php, site.proxy, site.commands) =
        (template.webRoot, template.isPHP ? php ?? phpLines.first : nil, nil, nil)
      if let start = template.start {
        let port = nextAppPort()
        (site.php, site.proxy) = (nil, port)
        site.commands =
          [SiteCommand(name: "Server", command: start, runs: true)] + template.more
        site.environment = template.values.merging(["PORT": "\(port)"]) { $1 }
      }
    }
    let hasSetup = FileManager.default.fileExists(
      atPath: folder.appending(path: Self.setupFile).path)
    if site.proxy == nil, !hasSetup { site.server = server }
    var keepsItsOwnData = false
    if case .template(let template, _) = origin, template.takesPostgreSQL {
      keepsItsOwnData = true
    }
    if case .template(let template, _) = origin, template.family != template {
      try? SiteSource.configureLaravel(
        folder, address: address(of: site)?.absoluteString ?? "",
        database: database.map {
          "postgresql://\($0.kind.user ?? "")@127.0.0.1:\($0.port)/"
            + Connections.databaseName(for: name)
        })
    }
    guard await addSite(site, newDatabaseOn: database) else { return false }
    guard case .template(let template, _) = origin,
      let saved = sites.first(where: { $0.name == name })
    else { return true }
    if !keepsItsOwnData {
      let link = saved.database.flatMap { link in
        services.first { $0.id == link.server }.map {
          (name: link.name, user: $0.kind.user ?? "", port: $0.port)
        }
      }
      try? SiteSource.configure(
        folder, address: address(of: saved)?.absoluteString ?? "",
        lines: connectionGroups(for: saved, keepingUser: false).flatMap(\.lines), database: link)
    } else if saved.database != nil {
      siteWork = localized("Making the tables of \(template.title)…")
      do {
        try await Task.detached { [launcherFolder] in
          try SiteSource.migrate(template, folder, launchers: launcherFolder)
        }.value
      } catch {
        siteFailure = localized(
          """
          The site is added, but its tables were not made: \
          \(String(error.localizedDescription.suffix(300)))
          """)
      }
    }
    return true
  }

  func connectionGroups(
    for site: Site, keepingUser: Bool = true
  ) -> [(title: String, lines: [String])] {
    var groups: [(title: String, lines: [String])] = []
    if let link = site.database, let server = services.first(where: { $0.id == link.server }) {
      groups.append(
        (
          localized("\(link.name) on \(server.title)"),
          envLines(of: server, database: link.name, for: site, keepingUser: keepingUser)
        ))
    }
    return groups + mailAndCaches.map { ($0.title, envLines(of: $0, database: "", for: site)) }
  }

  var mailAndCaches: [ServiceModel] {
    let caches = services.filter { $0.kind.category == .cache }
    return [
      services.first { $0.kind == .mailpit }, caches.first { $0.kind != .memcached },
      caches.first { $0.kind == .memcached },
    ].compactMap(\.self)
  }

  func envLines(
    of service: ServiceModel, database: String, for site: Site?, keepingUser keepsUser: Bool = true
  ) -> [String] {
    let (kind, port) = (service.kind, service.port)
    return switch kind.category {
    case .database:
      Connections.keepingOwnUser(
        Connections.database(kind, port: port, name: database), inEnvOf: keepsUser ? site : nil)
    case .store: Connections.store(kind, port: port, database: database)
    case .cache:
      Connections.cache(
        kind, port: port, number: site?.cacheNumber,
        ownCacheDatabase: site.map {
          FileManager.default.fileExists(atPath: $0.folder.appending(path: "artisan").path)
        } ?? false)
    default: kind == .mailpit ? Connections.mail(port: port) : []
    }
  }

  func storeGroups(for site: Site) -> [(title: String, lines: [String])] {
    let name = site.database?.name ?? Connections.databaseName(for: site.name)
    return services.filter { $0.kind.category == .store }.map {
      ($0.title, envLines(of: $0, database: name, for: site))
    }
  }

  func connectionLines(for site: Site) -> [String] {
    connectionGroups(for: site).flatMap(\.lines)
  }

  var envCopyName: String { ".env.before-\(appName.lowercased())" }

  func openDatabase(of site: Site) async -> Bool {
    guard let link = site.database,
      let server = services.first(where: { $0.id == link.server }),
      let page = await databaseLink(for: server, database: link.name)
    else { return false }
    return OpenIn.browse(page)
  }

  func openMail() async -> Bool {
    guard let mail = services.first(where: { $0.kind == .mailpit }), let page = await page(of: mail)
    else { return false }
    return OpenIn.browse(page)
  }

  func addSite(_ site: Site, starting: Bool = true) async -> Bool {
    guard !sites.contains(where: { $0.name == site.name }) else {
      siteFailure = localized("A site named \(site.name) already exists.")
      return false
    }
    var site = site
    if site.cacheNumber == nil, services.contains(where: { $0.kind.category == .cache }) {
      site.cacheNumber = Connections.freeCacheNumber(among: sites)
    }
    guard await save(site) else { return false }
    if starting, webService?.isRunning == true {
      await start(site)
    } else {
      if starting { startedSites.insert(site.name) }
      await web?.start(onlySitesNamed: startedSites)
    }
    let warning = siteFailure
    selection = .site(site.name)
    siteFailure = warning
    return true
  }

  func change(_ name: String, _ edit: @escaping (inout Site) -> Void) async {
    let earlier = lastSiteChange
    let change = Task {
      await earlier?.value
      guard var site = sites.first(where: { $0.name == name }) else { return }
      edit(&site)
      _ = await save(site)
    }
    lastSiteChange = change
    await change.value
  }

  func save(_ site: Site) async -> Bool {
    guard let web, let webService else { return false }
    let site = withStartSwitch(site)
    do {
      try await web.save(site)
      siteFailure = nil
    } catch {
      siteFailure = error.localizedDescription
    }
    sites = web.store.all()
    let isSaved = sites.contains {
      $0.name == site.name && $0.documentRoot.path == site.documentRoot.path
        && $0.php == site.php && $0.extraNames == site.extraNames && $0.server == site.server
        && $0.rules == site.rules && $0.environment == site.environment
        && $0.commands == site.commands && $0.proxy == site.proxy
        && $0.cacheNumber == site.cacheNumber && $0.database == site.database
        && $0.title == site.title && $0.uses == site.uses && $0.usesNot == site.usesNot
        && $0.startsAtOpen == site.startsAtOpen && $0.sleeps == site.sleeps
        && $0.setAside == site.setAside
    }
    refreshPHP()
    guard isSaved else { return false }
    if !webService.isRunning { await webService.toggle() }
    return true
  }

  func rename(_ site: Site, to entry: String) async {
    await closePublicLink(for: site.name)
    let name = entry.trimmingCharacters(in: .whitespaces).lowercased()
      .replacing(/\.local$/, with: "")
    guard let web, name != site.name else { return }
    var renamed = site
    renamed.name = name
    if let problem = renamed.problem {
      siteFailure = problem
    } else if sites.contains(where: { $0.name == name }) {
      siteFailure = localized("A site named \(name) already exists.")
    } else {
      do {
        try await web.remove(site.name)
        if await save(renamed) {
          if startedSites.remove(site.name) != nil { startedSites.insert(name) }
          await web.start(onlySitesNamed: startedSites)
          selection = .site(name)
        } else {
          let failure = siteFailure
          _ = await save(site)
          siteFailure = failure
        }
      } catch {
        siteFailure = error.localizedDescription
      }
    }
  }

  func removeSite(_ site: Site) async {
    guard let web else { return }
    do {
      await closePublicLink(for: site.name)
      try await web.remove(site.name)
      startedSites.remove(site.name)
      sites = web.store.all()
      record(removed: site)
      refreshPHP()
      selection = sites.first.map { .site($0.name) } ?? .home
    } catch {
      siteFailure = error.localizedDescription
    }
  }

  func trustCertificate() async {
    guard let authority = web?.authority else { return }
    do {
      try await Task.detached { try authority.trust() }.value
      siteFailure = nil
    } catch {
      siteFailure = error.localizedDescription
    }
    certificateIsTrusted = authority.isTrusted
  }

  nonisolated static let authorityName = "\(appName) Local Authority"

  func certificateForDevices() async -> URL? {
    guard let authority = web?.authority else { return nil }
    return try? await Task.detached {
      try authority.certificateForDevices(named: Self.authorityName)
    }.value
  }

  func databaseInEnv(
    of site: Site
  ) -> (name: String, text: String, server: ServiceModel?, link: SiteDatabase?)? {
    guard let named = Connections.databaseNamed(inEnvOf: site.folder) else { return nil }
    let onPort = databaseServers.filter { $0.port == named.port }
    let server = onPort.first(where: \.isRunning) ?? onPort.first
    let place =
      server?.title
      ?? named.port.map { localized("port \(String($0)), not a server of \(appName)") }
    return (
      named.name, place.map { localized("\(named.name) on \($0)") } ?? named.name, server,
      server.flatMap { server in
        server.databases.contains(named.name)
          ? SiteDatabase(server: server.id, name: named.name) : nil
      }
    )
  }

  func makeDatabase(_ name: String, on server: ServiceModel, for site: Site) async {
    await server.refreshDatabases()
    if !server.databases.contains(name) { await server.createDatabase(name) }
    if let failure = server.databaseFailure {
      siteFailure = failure
    } else {
      await change(site.name) { $0.database = SiteDatabase(server: server.id, name: name) }
    }
  }

  func address(of site: Site) -> URL? {
    URL(string: "https://\(site.address)\(httpsPort == 443 ? "" : ":\(httpsPort)")")
  }

  // note: a git worktree of a site, served at <branch>.<site>.local (Worktrees); the copy's
  // title names the branch and its address is that name.
  func branches(of site: Site) -> [Site] {
    Worktrees.sites(of: site, taken: Set(sites.flatMap(\.names))).map { branch in
      var shown = branch
      shown.name = String(branch.extraNames[0].dropLast(6))
      shown.title = branch.title.map { String($0.dropFirst((site.title ?? site.name).count + 2)) }
      return shown
    }
  }

  func suggestion(for folder: URL) -> Site {
    let files = FileManager.default
    let has: (String) -> Bool = { files.fileExists(atPath: folder.appending(path: $0).path) }
    let webRoot = ["public", "web", "public_html"].first {
      has("\($0)/index.php") || has("\($0)/index.html")
    }
    let usesPHP = has("\(webRoot ?? ".")/index.php") || has("composer.json")
    if let saved = try? Data(contentsOf: folder.appending(path: Self.setupFile)),
      let setup = try? JSONDecoder().decode(SiteSetup.self, from: saved)
    {
      return setup.site(in: folder, port: nextAppPort())
    }
    let name = folder.lastPathComponent.lowercased().replacing("_", with: "-")
    let asked = (try? String(contentsOf: folder.appending(path: ".php-version"), encoding: .utf8))
      .flatMap { Launchers.line(askedBy: $0, of: .php, among: phpLines) }
    var site = Site(
      name: Site.isValidName(name) ? name : "", folder: folder, webRoot: webRoot,
      php: usesPHP ? asked ?? phpLines.first : nil)
    let found = site.framework
    var start = found?.start ?? (has("config.ru") ? "bundle exec rackup --port $PORT" : nil)
    if has("manage.py"), has(".venv/bin/python") {
      start = start?.replacing("python3 ", with: ".venv/bin/python ", maxReplacements: 1)
    }
    let scripts =
      (try? Data(contentsOf: folder.appending(path: "package.json")))
      .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
      .flatMap { $0["scripts"] as? [String: Any] }
    if !usesPHP, webRoot == nil, !has("index.html") || scripts?["dev"] != nil, let start {
      let port = nextAppPort()
      site.proxy = port
      site.commands =
        [SiteCommand(name: "Server", command: start, runs: true)] + (found?.more ?? [])
      site.environment = (found?.values ?? [:]).merging(["PORT": "\(port)"]) { $1 }
    }
    return site
  }

  static let setupFile = ".\(appName.lowercased()).json"

  func saveSetup(of site: Site) {
    let coder = JSONEncoder()
    coder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    do {
      try coder.encode(SiteSetup(of: site))
        .write(to: site.folder.appending(path: Self.setupFile), options: .atomic)
      siteFailure = nil
    } catch {
      siteFailure = error.localizedDescription
    }
  }

  // note: the folder is copied whole beside the first one; the copy gets no database, no
  // extra names and is not shared.
  func duplicate(_ site: Site, as entry: String) async -> Bool {
    let name = entry.replacing(".local", with: "")
    let folder = site.folder.deletingLastPathComponent().appending(path: name)
    var named = site
    (named.name, named.extraNames) = (name, [])
    guard Site.isValidName(name), !sites.contains(where: { $0.name == name }),
      await web?.refusal(of: named) == nil, !FileManager.default.fileExists(atPath: folder.path)
    else {
      siteFailure = localized("Choose a name no site and no folder beside this one has.")
      return false
    }
    siteWork = localized("Copying \(site.folder.lastPathComponent)…")
    defer { siteWork = nil }
    do {
      try await Task.detached { [from = site.folder] in
        try FileManager.default.copyItem(at: from, to: folder)
      }.value
    } catch {
      siteFailure = error.localizedDescription
      return false
    }
    var copy = site
    (copy.name, copy.folder, copy.extraNames) = (name, folder, [])
    (copy.shared, copy.database, copy.cacheNumber) = (nil, nil, nil)
    if let port = site.proxy {
      copy.proxy = nextAppPort()
      if copy.environment?["PORT"] == "\(port)" {
        copy.environment?["PORT"] = "\(copy.proxy ?? 0)"
      }
    }
    return await addSite(copy)
  }

  func offer(forPHP line: String) -> ServiceOffer? {
    offers.first { $0.kind == .php && $0.kind.line(ofVersion: $0.entry.version) == line }
  }

  func installPHP(for site: Site) async {
    guard let line = site.php, let offer = offer(forPHP: line) else { return }
    await install(offer)
    selection = .site(site.name)
  }

  func editPHPValues(of site: Site) {
    let file = site.documentRoot.appending(path: ".user.ini")
    if !FileManager.default.fileExists(atPath: file.path) {
      let hint = "; PHP values for this site only, one per line, such as memory_limit = 512M\n"
      try? Data(hint.utf8).write(to: file)
    }
    OpenIn.open(file, with: OpenIn.editor ?? URL(filePath: "/System/Applications/TextEdit.app"))
  }

  // note: an update stays inside its version line, so a database never moves to a new major
  // version by itself.
  var installedPrograms: [(kind: ServiceKind, version: String)] {
    let tools = Self.webTools.compactMap { kind in
      toolPrograms[kind.id].map { (kind, $0.version) }
    }
    return services.map { ($0.kind, $0.version) } + phpVersions.values.map { (ServiceKind.php, $0) }
      + nodeVersions.map { (ServiceKind.node, $0) } + runtimeVersions.map { ($0.kind, $0.version) }
      + tools
      + (composerVersion.map { [(ServiceKind.composer, $0)] } ?? [])
  }

  var availableUpdates: [String] { updates.map(\.title) }

  var updates: [ProgramUpdate] {
    let entries = catalog?.entries() ?? []
    var seen: Set<String> = []
    return installedPrograms.compactMap { program in
      update(for: program.kind, version: program.version, in: entries).map {
        ProgramUpdate(
          kind: program.kind, installed: program.version, version: $0.version,
          shown: page(of: program.kind, version: program.version),
          adds: extensionsAdded(by: $0, to: program))
      }
    }
    .filter { seen.insert($0.title).inserted }
  }

  private func extensionsAdded(
    by entry: CatalogEntry, to program: (kind: ServiceKind, version: String)
  ) -> [String] {
    guard program.kind == .php, let offered = entry.extensions,
      let installed = locations.allInstalled("php").first(where: { $0.version == program.version })
    else { return [] }
    return Set(offered.keys).subtracting(PHP.loadable(installed)).sorted()
  }

  private func page(of kind: ServiceKind, version: String) -> Selection {
    if let service = services.first(where: { $0.kind == kind && $0.version == version }) {
      return .service(service.id)
    }
    return switch kind.category {
    case .language: .language("\(kind.id)-\(kind.line(ofVersion: version))")
    case .tool where kind == .composer: .language("php-\(phpLines.first ?? "")")
    default: .tool(kind.id)
    }
  }

  @discardableResult func installUpdates(
    of name: String? = nil, line: String? = nil
  ) async -> [CatalogEntry] {
    var updated: [CatalogEntry] = []
    var failure: String?
    defer { installFailure = failure ?? installFailure }
    for (kind, version) in installedPrograms
    where (name == nil || name == kind.id)
      && (line == nil || line == kind.line(ofVersion: version))
    {
      if let entry = update(for: kind, version: version) {
        await update(kind, from: version, to: entry)
        failure = failure ?? installFailure
        let isThere = locations.allInstalled(kind.id).contains {
          $0.version == entry.version && $0.build >= entry.build
        }
        if isThere { updated.append(entry) }
      }
    }
    return updated
  }

  // note: each server has its own day, so one that was stopped is backed up when it runs
  // later that day, and one whose backup failed is tried again at the next hour and told once.
  func backUpDaily(on day: Date = .now) async {
    let today = day.formatted(.iso8601.year().month().day())
    let read = { (key: String) in
      (self.defaults.dictionary(forKey: key) as? [String: String] ?? [:]).filter {
        $0.value == today
      }
    }
    var (done, told) = (read("dailyBackups"), read("dailyBackupsFailed"))
    for server in backedUpServers {
      if case .starting = server.state, server.startFailure == nil { continue }
      guard server.isRunning else { continue }
      await server.refreshDatabases()
      var failure = server.databaseFailure
      for name in server.databases where done["\(server.id)/\(name)"] == nil {
        await server.backUp(name, label: "daily")
        if let reason = server.databaseFailure {
          failure = failure ?? "\(name): \(reason)"
        } else {
          done["\(server.id)/\(name)"] = today
        }
        let daily = (server.backups[name] ?? []).filter {
          $0.file.lastPathComponent.contains("-daily.")
        }
        for old in daily.dropFirst(7) { server.delete(old, of: name) }
      }
      guard let failure, told[server.id] == nil else { continue }
      Self.tells?(.backupFailed(server, failure))
      told[server.id] = today
    }
    defaults.set(done, forKey: "dailyBackups")
    defaults.set(told, forKey: "dailyBackupsFailed")
  }

  // note: a site with a command that is on starts when the app opens until the person says
  // otherwise, which is stored as false; nil is "never chosen".
  private func withStartSwitch(_ site: Site) -> Site {
    var site = site
    if site.startsAtOpen == nil, (site.commands ?? []).contains(where: \.isOn) {
      site.startsAtOpen = true
    }
    return site
  }

  private func giveSitesTheirStartSwitch() {
    guard let store = web?.store else { return }
    for site in sites where withStartSwitch(site).startsAtOpen != site.startsAtOpen {
      try? store.save(withStartSwitch(site))
    }
    sites = store.all()
  }

  private func renameUse(_ old: String, to new: String) {
    guard let store = web?.store else { return }
    for var site in sites
    where site.uses?.contains(old) == true || site.usesNot?.contains(old) == true {
      site.uses = site.uses?.map { $0 == old ? new : $0 }
      site.usesNot = site.usesNot?.map { $0 == old ? new : $0 }
      try? store.save(site)
    }
    sites = store.all()
  }

  private func keepHouse() {
    Task { [weak self] in
      try? await Task.sleep(for: .seconds(30))
      while let self, !Task.isCancelled {
        await Task.detached { [locations = self.locations] in locations.trimLogs() }.value
        try? await self.web?.renewCertificates()
        if self.defaults.bool(forKey: "updatesByThemselves") { await self.installUpdates() }
        if self.defaults.bool(forKey: "backsUpDaily") { await self.backUpDaily() }
        try? await Task.sleep(for: .seconds(3600))
      }
    }
  }

  func server(of site: Site) -> String? {
    site.usesNginx ? services.first { $0.kind == .nginx }?.title : nil
  }

  func logs(of site: Site) -> [URL] {
    ["error", "access"].map { locations.logs.appending(path: "site-\(site.name)-\($0).log") }
      + (site.php == nil ? [] : [PHP.log(of: site, in: locations.logs)])
      + [Self.laravelLog(in: site.folder)].compactMap(\.self)
      + (site.commands ?? []).map {
        locations.logs.appending(path: "\(WebServer.commandID(site, $0)).log")
      }
  }

  func slowestRequests(of site: Site) async -> (requests: Int, slowest: [RequestTime]) {
    let log = locations.logs.appending(path: "site-\(site.name)-access.log")
    return await Task.detached { RequestTimes.slowest(inLog: log) }.value
  }

  func choice(of option: ServiceOption, for service: ServiceModel) -> Int {
    let chosen = defaults.integer(forKey: service.kind.optionKey(option, of: service.program))
    return option.choices.indices.contains(chosen) ? chosen : 0
  }

  func setChoice(_ index: Int, of option: ServiceOption, for service: ServiceModel) async {
    _ = await replace(service, with: service.program) {
      self.defaults.set(index, forKey: service.kind.optionKey(option, of: service.program))
    }
  }

  @discardableResult
  func setPort(_ port: Int, key: String? = nil, of service: ServiceModel) async -> ServiceModel? {
    guard (service.kind.lowestPort...65535).contains(port) else { return nil }
    return await replace(service, with: service.program) {
      self.defaults.set(port, forKey: key ?? service.portKey)
    }
  }

  // note: what starts when the app opens is started first: a service that is replaced before its
  // start was not running yet, and would stay stopped.
  private func replace(
    _ service: ServiceModel, with program: InstalledProgram, change: () -> Void = {}
  ) async -> ServiceModel? {
    await opening?.value
    guard services.contains(where: { $0 === service }), replacing.insert(service.id).inserted
    else { return nil }
    defer { replacing.remove(service.id) }
    if service.kind == .nginx {
      change()
      guard let webService else { return nil }
      _ = await replace(webService, with: webService.program)
      return services.first { $0.kind == .nginx }
    }
    while service.kind == .apache, service.isChanging {
      try? await Task.sleep(for: .milliseconds(50))
    }
    let wasRunning = service.isRunning
    await service.stop()
    change()
    if service.kind == .apache {
      await web?.retire()
      httpsPort = ServiceKind.port(named: "httpsPort", in: defaults, default: 443)
    }
    services.removeAll { $0 === service || (service.kind == .apache && $0.kind == .nginx) }
    add(service.kind, program)
    let changed = services.first { $0.id == service.kind.instance(program) }
    if wasRunning { await changed?.toggle() }
    refreshPHP()
    try? await web?.apply()
    return changed
  }

  func update(
    for kind: ServiceKind, version: String, in entries: [CatalogEntry]? = nil
  ) -> CatalogEntry? {
    let build = locations.allInstalled(kind.id).first { $0.version == version }?.build ?? 1
    return kind.newestOfEachLine(entries ?? catalog?.entries() ?? []).first {
      kind.isSameLine($0.version, version)
        && ($0.version.compare(version, options: .numeric) == .orderedDescending
          || ($0.version == version && $0.build > build))
    }
  }

  // note: the earlier program folder is removed once the newer one is in place; the data
  // folder is shared by every version of a line and is not touched. A newer build of the
  // same version goes into the same folder, so its service is stopped first; after an update
  // of a language every running command of a site is started again, so none keeps the earlier
  // files. The page that is open follows a program with one line to its new number.
  func update(_ kind: ServiceKind, from version: String, to entry: CatalogEntry) async {
    await opening?.value
    guard let catalog, !installing.contains(entry.id) else { return }
    installing.insert(entry.id)
    defer { (_, downloads[entry.id]) = (installing.remove(entry.id), nil) }
    let service = services.first { $0.kind == kind && $0.version == version }
    let wasRunning = service?.isRunning == true
    let isRebuild = entry.version == version
    if isRebuild { await service?.stop() }
    do {
      let program = try await Task.detached { [locations, hears = hears(entry.id)] in
        try await catalog.install(entry, into: locations, told: hears)
      }.value
      let earlier = locations.allInstalled(kind.id).filter { $0.version == version && !isRebuild }
      let (before, now) = (
        "\(kind.id)-\(kind.line(ofVersion: version))", kind.instance(program)
      )
      if selection == .language(before) { selection = .language(now) }
      if let service {
        let changed = await replace(service, with: program)
        if selection == .service(before) { selection = .service(now) }
        if wasRunning, changed?.isRunning == false { await changed?.toggle() }
      } else {
        refreshPHP()
        try? await web?.apply()
      }
      if kind.category == .language { await web?.restartCommands() }
      for program in earlier { try? FileManager.default.removeItem(at: program.directory) }
      installFailure = nil
    } catch {
      installFailure = error.localizedDescription
      if wasRunning, service?.isRunning == false { await service?.toggle() }
    }
  }

  func holder(ofPort port: Int) -> String? {
    if port == httpsPort { return webService?.title ?? "Apache" }
    let service = services.first {
      $0.port == port || $0.kind.otherPort(for: $0.port) == port
    }
    let base = ServiceKind.php.port(in: defaults)
    return service?.title
      ?? phpLines.first { PHP.port(of: $0, base: base) == port }.map { "PHP \($0)" }
  }

  func holder(ofPort port: Int, wantedBy service: ServiceModel) -> ServiceModel? {
    services.first {
      $0 !== service && $0.isRunning && ($0.port == port || $0.kind.otherPort(for: $0.port) == port)
    }
  }

  // note: two lines of one kind kept the kind's one port before 1.1: the one that runs, or else
  // the first of the list, keeps it, and the others are told.
  func sharer(ofPortOf service: ServiceModel) -> ServiceModel? {
    guard !service.isRunning else { return nil }
    return services.first { $0 !== service && $0.isRunning && $0.port == service.port }
      ?? services.prefix { $0 !== service }.first { $0.port == service.port }
  }

  // note: a service that failed at the taken port is started at the new one.
  func useFreePort(_ free: Int, insteadOf taken: Int, for service: ServiceModel) async {
    let failed = service.takenPort != nil
    let key = service.kind == .apache && taken == httpsPort ? "httpsPort" : nil
    let changed = await setPort(free, key: key, of: service)
    if failed { await changed?.toggle() }
  }

  func freePort(for service: ServiceModel, insteadOf taken: Int) -> Int {
    let isOther = taken == service.kind.otherPort(for: service.port)
    return freePort(insteadOf: isOther ? service.port : taken, for: service.kind)
  }

  // note: the port a kind has by default stays free for its first line, installed or not.
  func freePort(insteadOf taken: Int, for kind: ServiceKind? = nil) -> Int {
    let ofKinds = Self.kinds.filter { $0 != kind }.map { $0.port(in: defaults) }
    let isFree = { (port: Int) in
      !somethingListens(on: port) && port != self.httpsPort && !ofKinds.contains(port)
        && !self.services.contains {
          $0.port == port || $0.kind.otherPort(for: $0.port) == port
        }
    }
    let first = taken < 1024 ? taken + 8000 : taken + 1
    return (first..<first + 100).first {
      isFree($0) && kind?.otherPort(for: $0).map(isFree) != false
    } ?? first
  }

  private func givePort(to program: InstalledProgram, of kind: ServiceKind) {
    let port = kind.port(of: program, in: defaults)
    guard services.contains(where: { $0.port == port }) else { return }
    defaults.set(
      freePort(insteadOf: port, for: kind),
      forKey: ServiceKind.portKey(of: kind.instance(program)))
  }

  var logFolder: URL { locations.logs }

  func show(log: URL?) {
    wantedLog = log
    selection = .logs
  }

  static let siteLogs = [
    "var/log/dev.log", "var/log/prod.log", "wp-content/debug.log", "log/development.log",
  ]

  // note: Laravel's channel "single" writes laravel.log and "daily" a file for each day; the
  // one that was written last is the one in use.
  static func laravelLog(in folder: URL) -> URL? {
    let logs = folder.appending(path: "storage/logs")
    return ((try? FileManager.default.contentsOfDirectory(atPath: logs.path)) ?? [])
      .filter { $0.wholeMatch(of: /laravel(-\d{4}-\d{2}-\d{2})?\.log/) != nil }
      .map { logs.appending(path: $0) }.max { changed($0) < changed($1) }
  }

  // note: a site's own log is found at the places Laravel, Symfony, WordPress, Rails and
  // CodeIgniter write it; another framework's file is opened from the site's folder.
  var logSources: [LogSource] {
    let files = FileManager.default
    let own = ((try? files.contentsOfDirectory(atPath: locations.logs.path)) ?? [])
      .filter { $0.hasSuffix(".log") }.sorted()
      .map { LogSource(title: $0, file: locations.logs.appending(path: $0)) }
    let ofSites = sites.flatMap { site in
      let dated = site.folder.appending(path: "writable/logs")
      let newest = ((try? files.contentsOfDirectory(atPath: dated.path)) ?? [])
        .filter { $0.hasSuffix(".log") }.max().map { "writable/logs/\($0)" }
      return
        ([Self.laravelLog(in: site.folder)].compactMap(\.self)
        + (Self.siteLogs + [newest].compactMap(\.self)).map { site.folder.appending(path: $0) }
        .filter { files.fileExists(atPath: $0.path) })
        .map { LogSource(title: "\(site.address): \($0.lastPathComponent)", file: $0) }
    }
    return own + ofSites
  }

  func stopAll() async {
    let stop = Task {
      startedSites = []
      heldSites = Set(sites.filter { $0.sleeps == true }.map(\.name))
      await web?.hold(heldSites)
      await closePublicLinks()
      for service in services { await service.stop() }
      await web?.start(onlySitesNamed: [])
    }
    allStop = stop
    await stop.value
  }

  func startAll() async {
    startedSites = Set(sites.map(\.name))
    heldSites = []
    await web?.hold(heldSites)
    await web?.start(onlySitesNamed: startedSites)
    for service in services where !service.isRunning { await service.toggle() }
  }

  var launcherFolder: URL { Launchers.folder(in: locations) }

  private var terminalLines: [String] { ShellProfile.lines(for: launcherFolder, appName: appName) }

  var commands: [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: launcherFolder.path)) ?? []).sorted()
  }

  func setUsesTerminal(_ isOn: Bool) {
    do {
      try ShellProfile.set(isOn, terminalLines, in: shellProfile)
      terminalFailure = nil
    } catch {
      terminalFailure = error.localizedDescription
    }
    usesTerminal = ShellProfile.has(terminalLines, in: shellProfile)
  }

  func uses(_ shell: Shell) -> Bool { shellsInUse.contains(shell.id) }

  func setUses(_ isOn: Bool, _ shell: Shell) {
    do {
      try ShellProfile.set(
        isOn, shell.lines(for: launcherFolder, appName: appName), in: shell.file)
      terminalFailure = nil
    } catch {
      terminalFailure = error.localizedDescription
    }
    refreshShells()
  }

  private func refreshShells() {
    shellsInUse = Set(
      otherShells.filter {
        ShellProfile.has($0.lines(for: launcherFolder, appName: appName), in: $0.file)
      }.map(\.id))
  }

  func agentSetting(_ key: String, default value: Bool) -> Bool {
    defaults.object(forKey: key) as? Bool ?? value
  }

  var ownCommand: URL { launcherFolder.appending(path: appName.lowercased()) }

  private func refreshPHP() {
    phpVersions = PHP.lines(in: locations).mapValues(\.version)
    phpLines = phpVersions.keys.sorted {
      $0.compare($1, options: .numeric) == .orderedDescending
    }
    nodeVersions = ServiceKind.node.installed(in: locations).map(\.version)
    runtimeVersions = ServiceKind.runtimes.flatMap { runtime in
      runtime.kind.installed(in: locations).map { (runtime.kind, $0.version) }
    }
    toolPrograms = Dictionary(
      uniqueKeysWithValues: Self.webTools.compactMap { kind in
        kind.installed(in: locations).first.map { (kind.id, $0) }
      })
    let ownCommand = Bundle.main.executablePath.map {
      (
        name: appName.lowercased(),
        arguments: [$0] + CommandLine.arguments.dropFirst() + ["-command"]
      )
    }
    _ = try? Launchers.write(
      in: locations, options: phpOptions,
      clients: services.map { ClientTarget(kind: $0.kind, program: $0.program, port: $0.port) },
      command: ownCommand)
    try? ServiceKind.writeAdminerServers(
      databaseServers.map { ($0.kind, $0.program, $0.port) },
      adminer: toolPrograms["adminer"], in: locations)
    writeStartPage()
    sharedTools.withLock { [tools] in $0 = tools }
    if toolPrograms["phpmyadmin"] != nil {
      try? ServiceKind.writePHPMyAdminConfig(
        mysqlServers.map { ($0.title, $0.port) }, in: locations)
    }
  }

  private func note(_ state: Announcement, of name: String) {
    announced[name] = state
    guard state == .waiting else {
      if state == .announced {
        namesWithoutAnswer.remove(name)
      } else {
        namesWithoutAnswer.insert(name)
      }
      return
    }
    Task {
      try? await Task.sleep(for: .seconds(2))
      if announced[name] == .waiting { namesWithoutAnswer.insert(name) }
    }
  }

  private func add(_ kind: ServiceKind, _ program: InstalledProgram) {
    kind.takeOverEarlierSettings(for: program, in: locations, defaults: defaults)
    let port = kind.port(of: program, in: defaults)
    if kind == .apache {
      let nginx = ServiceKind.nginx.installed(in: locations).first
      if let nginx {
        ServiceKind.nginx.takeOverEarlierSettings(for: nginx, in: locations, defaults: defaults)
      }
      waker?.stop()
      waker = try? Waker { [weak self] host in await self?.wake(host) ?? false }
      let web = WebServer(
        program: program, locations: locations, httpPort: port, httpsPort: httpsPort,
        authorityName: Self.authorityName,
        phpBasePort: ServiceKind.php.port(in: defaults),
        phpOptions: { [sharedPHPOptions] in sharedPHPOptions.withLock { $0 } },
        tools: { [sharedTools] in sharedTools.withLock { $0 } },
        nginx: nginx, nginxPort: nginx.map { ServiceKind.nginx.port(of: $0, in: defaults) } ?? 0,
        network: { [sharedInterface] in
          LocalNetwork.address(on: sharedInterface.withLock { $0 })
        },
        beforeCommands: { [weak self] in await self?.refreshPHP() }, startedSites: startedSites,
        wakePort: waker?.port,
        stoppedHint: Wording.$isPlain.withValue(false) {
          localized("Press Start on this site in \(appName).")
        })
      self.web = web
      commandStates = [:]
      Task { [weak self] in
        for await change in web.announcements { self?.note(change.state, of: change.name) }
      }
      Task { [weak self] in
        for await change in web.commandChanges { self?.note(change.state, ofCommand: change.id) }
      }
      if let nginx, let process = web.nginxProcess {
        services.append(
          ServiceModel(
            kind: .nginx, program: nginx, port: ServiceKind.nginx.port(of: nginx, in: defaults),
            process: process, log: locations.logs.appending(path: "nginx-error.log"),
            start: { try await web.startNginx() }, stop: { await web.stopNginx() }))
      }
      Task { [weak web] in
        for await _ in NWPathMonitor() { await web?.networkChanged() }
      }
      services.append(
        ServiceModel(
          kind: kind, program: program, port: port, process: web.process,
          log: locations.logs.appending(path: "apache-error.log"),
          start: { try await web.start() }, stop: { await web.stop() }))
    } else {
      let service = ServiceModel(
        kind: kind, program: program, port: port,
        command: kind.command(
          program, port: port, in: locations,
          extra: kind.optionArguments(of: program, in: defaults)))
      service.backupsFolder = { [locations] name in
        Backups.folder(server: kind.instance(program), database: name, in: locations)
      }
      service.ownSettings = kind.extraSettings(of: program, in: locations)
      service.movesToTrash = { [weak self] in try self?.movesToTrash($0) }
      services.append(service)
    }
    let order = [ServiceKind.apache.id, ServiceKind.nginx.id] + Self.kinds.dropFirst().map(\.id)
    services.sort {
      let (first, second) = (
        order.firstIndex(of: $0.kind.id) ?? 0, order.firstIndex(of: $1.kind.id) ?? 0
      )
      return first == second
        ? $0.version.compare($1.version, options: .numeric) == .orderedDescending : first < second
    }
    followUsesOfOneLine()
    refreshLinks()
  }

  private func followUsesOfOneLine() {
    for service in services where service.kind.hasOneLine {
      let named = Set(sites.flatMap { ($0.uses ?? []) + ($0.usesNot ?? []) })
      for old in named where old.hasPrefix("\(service.kind.id)-") && old != service.id {
        renameUse(old, to: service.id)
      }
    }
  }

  private func refreshLinks() {
    let ofMySQL = services.filter { $0.kind == .mysql || $0.kind == .mariadb }
    let socket = (ofMySQL.first { $0.port == 3306 } ?? ofMySQL.first).map {
      ServiceKind.socket(of: $0.kind, port: $0.port, in: locations)
    }
    phpOptions.mysqlSocket = socket
    phpOptions.mailCommand =
      catchesMail
      ? services.first { $0.kind == .mailpit }.map {
        ServiceKind.mailCommand($0.program, port: $0.port)
      } : nil
  }

  var dataFolder: URL { locations.root }

  var authorityCertificate: URL? { web?.authority.certificate }

  func newestBackup() async -> Date? {
    let servers = backedUpServers.map { $0.kind.instance($0.program) }
    return await Task.detached { [locations] in
      servers.compactMap { Backups.newest(server: $0, in: locations) }.max()
    }.value
  }

  func storage(of service: ServiceModel) async -> ServiceStorage {
    let instance = service.kind.instance(service.program)
    let (data, backups) = (locations.service(instance), locations.backups.appending(path: instance))
    return await Task.detached { [locations] in
      ServiceStorage(
        data: data, dataBytes: Locations.size(of: data), backups: backups,
        backupBytes: Locations.size(of: backups),
        lastBackup: Backups.newest(server: instance, in: locations))
    }.value
  }

  func measureStorage() async {
    let folders = [
      (localized("Languages, servers and tools"), locations.programs),
      (localized("Databases and settings"), locations.root.appending(path: "services")),
      (localized("Backups"), locations.backups), (localized("Logs"), locations.logs),
    ]
    storage = await Task.detached {
      folders.map { StorageRow(title: $0.0, folder: $0.1, bytes: Locations.size(of: $0.1)) }
    }.value
  }

  func users(of kind: ServiceKind, version: String) -> [String] {
    let line = kind.line(ofVersion: version)
    let using: (Site) -> Bool =
      switch kind {
      case .php: { $0.php == line }
      case .apache: { _ in true }
      case .nginx: { $0.usesNginx }
      default: { $0.database?.server == "\(kind.id)-\(line)" }
      }
    return sites.filter(using).map(\.address)
  }

  func canRemove(_ kind: ServiceKind, version: String) -> Bool {
    (kind != .apache && kind != .nginx) || users(of: kind, version: version).isEmpty
  }

  // note: the program goes, its data folder stays and is used again when the version is
  // installed again; a database server that has data is brought up first and each database
  // saved into Backups, a copy another version can load. The web server goes only when no
  // site is left on it.
  func remove(_ kind: ServiceKind, version: String) async {
    guard canRemove(kind, version: version) else { return }
    if let service = services.first(where: { $0.kind == kind && $0.version == version }) {
      if backedUpServers.contains(where: { $0 === service }),
        FileManager.default.fileExists(atPath: locations.service(service.id).path),
        await isUp(service, tries: 1200)
      {
        await service.refreshDatabases()
        for name in service.databases { await service.backUp(name, label: "removed") }
      }
      await service.stop()
      if kind == .apache {
        await web?.retire()
        web = nil
      }
      services.removeAll { $0 === service || (kind == .apache && $0.kind == .nginx) }
    }
    for program in locations.allInstalled(kind.id) where kind.isSameLine(program.version, version) {
      try? FileManager.default.removeItem(at: program.directory)
    }
    if kind == .nginx, let webService { _ = await replace(webService, with: webService.program) }
    refreshLinks()
    refreshPHP()
    try? await web?.apply()
    selection = .home
  }

  // note: the app itself and the project folders stay; the login item is the window's part,
  // because it belongs to the installed app and not to a data folder.
  func removeEverything(exportingTo folder: URL?) async -> Bool {
    if let folder {
      for service in backedUpServers
      where service.isRunning
        || FileManager.default.fileExists(atPath: locations.service(service.id).path)
      {
        let wasRunning = service.isRunning
        let isUp = await isUp(service, tries: 1200)
        if isUp { await service.refreshDatabases() }
        for name in service.databases where service.databaseFailure == nil {
          await service.saveDump(
            of: name,
            to: folder.appending(
              path: "\(service.id)-\(name)\(service.database?.backupSuffix ?? "")"))
        }
        let failure =
          service.startFailure ?? service.databaseFailure
          ?? (isUp ? nil : localized("It did not start."))
        if !wasRunning { await service.stop() }
        if let failure {
          removalFailure = localized("\(service.title): \(failure) Nothing was removed.")
          return false
        }
      }
    }
    await stopAll()
    await web?.retire()
    if let authority = web?.authority, authority.isTrusted {
      do {
        try await Task.detached { try authority.untrust() }.value
      } catch {
        removalFailure = localized(
          "The certificate is still trusted: \(error.localizedDescription) Nothing was removed.")
        return false
      }
    }
    setUsesTerminal(false)
    for shell in otherShells where terminalFailure == nil { setUses(false, shell) }
    controlServer?.stop()
    if let terminalFailure {
      removalFailure = localized("\(terminalFailure) Nothing was removed.")
      return false
    }
    for agent in agentConnections { agent.unlink(from: skillsFolder) }
    for folder in [locations.root, locations.logs] {
      try? FileManager.default.removeItem(at: folder)
    }
    for key in defaults.dictionaryRepresentation().keys { defaults.removeObject(forKey: key) }
    (web, services, sites, phpLines, nodeVersions, toolPrograms) = (nil, [], [], [], [], [:])
    runtimeVersions = []
    (removalFailure, isRemoved, selection) = (nil, true, .home)
    return true
  }
}
