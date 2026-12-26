import Core
import UserNotifications

struct Notice: Equatable, Sendable {
  var id: String
  var what: String
  var title: String
  var body: String
  var site: String?
  var service: String?
  var log: String?
  var canStartAgain = false
}

enum NoticePermission: Equatable, Sendable {
  case allowed, off, notAsked

  var words: String {
    switch self {
    case .allowed: localized("Allowed")
    case .off: localized("Not allowed")
    case .notAsked: localized("Not asked yet")
    }
  }
}

// note: four things are told, each only when it happened by itself: a server or a site's
// command that stopped or did not start, a daily backup that failed, a public link that ended.
// macOS is asked for permission from Settings or Check Setup, and otherwise at the first of them.
@MainActor enum Notices {
  nonisolated static var checkTitle: String { localized("Notifications") }
  static var deliver: (Notice) -> Void = send
  private static var waiting: [Notice] = []
  private static var flush: Task<Void, Never>?

  static func stopped(_ service: ServiceModel) {
    tell(
      .ended(
        service.title, id: service.id, ran: service.ranAWhile, log: service.log,
        service: service.id))
  }

  static func tell(_ notice: Notice) {
    waiting.append(notice)
    flush?.cancel()
    flush = Task {
      try? await Task.sleep(for: .seconds(1))
      guard !Task.isCancelled else { return }
      let all = waiting
      waiting = []
      for notice in gathered(all) { deliver(notice) }
    }
  }

  // note: several that stopped within a second are one notice, so a full disk is not ten.
  nonisolated static func gathered(_ all: [Notice]) -> [Notice] {
    let stopped = all.filter(\.canStartAgain)
    guard stopped.count > 1 else { return all }
    let one = Wording.$isPlain.withValue(false) {
      Notice(
        id: "several", what: "", title: localized("\(stopped.count) stopped unexpectedly"),
        body: localized("\(stopped.map(\.what).formatted(.list(type: .and))). Home lists them."))
    }
    return [one] + all.filter { !$0.canStartAgain }
  }

  nonisolated static func lastLine(of log: URL) -> String? {
    LogsView.tail(of: log, count: 20).lines.map { $0.text.trimmingCharacters(in: .whitespaces) }
      .last { line in
        !line.isEmpty
          && !line.contains(/Z \[notice\] (Stopped unexpectedly|Ended by itself) \(status/)
      }
      .map { String($0.prefix(160)) }
  }

  nonisolated static func check(_ permission: NoticePermission) -> SetupCheck {
    let detail =
      switch permission {
      case .allowed:
        localized(
          """
          \(appName) tells you when a server, a site's command or a public link stops by \
          itself, and when a daily backup fails.
          """)
      case .off:
        localized("Switched off. Allow them for \(appName) in System Settings, Notifications.")
      case .notAsked:
        localized(
          """
          Press Allow in \(appName)'s Settings, General, or under Check Setup, to hear of a \
          server that stopped while the window is closed.
          """)
      }
    return SetupCheck(
      title: checkTitle, state: permission.words, detail: detail,
      passed: permission == .allowed, isOptional: true)
  }

  nonisolated static func permission() async -> NoticePermission {
    switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
    case .notDetermined: .notAsked
    case .denied: .off
    default: .allowed
    }
  }

  // note: for the command, which answers before the app's own loop runs; no answer within
  // two seconds leaves the line out.
  nonisolated static func permissionNow() -> NoticePermission? {
    nonisolated(unsafe) var found: NoticePermission?
    let answered = DispatchSemaphore(value: 0)
    Task.detached {
      found = await permission()
      answered.signal()
    }
    return answered.wait(timeout: .now() + 2) == .success ? found : nil
  }

  nonisolated static func ask() async {
    _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])
  }

  static func start(delegate: UNUserNotificationCenterDelegate) {
    let center = UNUserNotificationCenter.current()
    center.delegate = delegate
    center.setNotificationCategories([
      UNNotificationCategory(
        identifier: "stopped",
        actions: [
          UNNotificationAction(identifier: "start", title: localized("Start Again")),
          UNNotificationAction(
            identifier: "log", title: localized("Show Log"), options: [.foreground]),
        ], intentIdentifiers: [])
    ])
  }

  nonisolated private static func send(_ notice: Notice) {
    UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { isAllowed, _ in
      guard isAllowed else { return }
      let content = UNMutableNotificationContent()
      (content.title, content.body) = (notice.title, notice.body)
      content.categoryIdentifier = notice.canStartAgain ? "stopped" : ""
      content.userInfo = ["site": notice.site, "service": notice.service, "log": notice.log]
        .compactMapValues { $0 }
      UNUserNotificationCenter.current().add(
        UNNotificationRequest(identifier: notice.id, content: content, trigger: nil))
    }
  }
}

extension Notice {
  static let aWhile = Duration.seconds(5)

  static func ended(
    _ what: String, id: String, ran: Bool, cleanly: Bool = false, log: URL, site: String? = nil,
    service: String? = nil
  ) -> Notice {
    Wording.$isPlain.withValue(false) {
      let last =
        Notices.lastLine(of: log).map { localized("Last in its log: \($0)") }
        ?? localized("Its log is empty.")
      return Notice(
        id: id, what: what,
        title: cleanly
          ? localized("\(what) ended by itself")
          : ran ? localized("\(what) stopped unexpectedly") : localized("\(what) did not start"),
        body: ran || cleanly
          ? localized("\(appName) did not start it again. \(last)") : last,
        site: site, service: service, log: log.path, canStartAgain: true)
    }
  }

  static func backupFailed(_ server: ServiceModel, _ reason: String) -> Notice {
    Wording.$isPlain.withValue(false) {
      Notice(
        id: "backup \(server.id)", what: server.title,
        title: localized("The daily backup of \(server.title) failed"),
        body: localized("\(reason) \(appName) tries again within the hour."), service: server.id)
    }
  }

  static func linkEnded(_ site: Site) -> Notice {
    Wording.$isPlain.withValue(false) {
      Notice(
        id: "link \(site.name)", what: site.label,
        title: localized("The public link of \(site.label) ended"),
        body: localized(
          "It ended by itself. Switch it on again on the site's page for a new address."),
        site: site.name)
    }
  }
}

extension AppModel {
  func refreshNoticePermission() async {
    let found = await Notices.permission()
    if found != noticePermission { noticePermission = found }
  }

  func allowNotices() async {
    await Notices.ask()
    await checkSetup()
  }

  // note: a click shows the page of what the notice names, in the window, which is opened
  // when it was closed; "Start Again" works without bringing the app forward.
  func answer(notice action: String, site: String?, service: String?, log: String?) async {
    let (site, service) = (
      sites.first { $0.name == site }, services.first { $0.id == service }
    )
    switch action {
    case UNNotificationDismissActionIdentifier: break
    case "start":
      if let service, !service.isRunning { await service.toggle() }
      if let site { await start(site) }
    case "log":
      show(log: log.map { URL(filePath: $0) })
      showWindow?()
    default:
      selection = site.map { .site($0.name) } ?? service.map { .service($0.id) } ?? .home
      showWindow?()
    }
  }
}

extension AppDelegate: UNUserNotificationCenterDelegate {
  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    completionHandler([.banner, .list])
  }

  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    let action = response.actionIdentifier
    let told = response.notification.request.content.userInfo
    let (site, service, log) = (
      told["site"] as? String, told["service"] as? String, told["log"] as? String
    )
    Task { @MainActor in
      await self.model.answer(notice: action, site: site, service: service, log: log)
    }
    completionHandler()
  }
}
