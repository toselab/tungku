import Core
import SwiftUI

struct SiteStatus: Equatable {
  enum Level {
    case running, starting, sleeping, stopped, attention

    static let byNeed: [Level] = [.attention, .starting, .running, .sleeping, .stopped]

    var title: String {
      switch self {
      case .running: localized("Running")
      case .starting: localized("Starting")
      case .sleeping: localized("Sleeping")
      case .stopped: localized("Stopped")
      case .attention: localized("Needs Attention")
      }
    }
  }

  let level: Level
  let text: String
  var isOfServer = false

  var word: String? { level == .running ? nil : level.title }
  var isUp: Bool { level == .running || level == .starting }
  var symbol: String {
    switch level {
    case .running: "circle.fill"
    case .starting: "circle.dotted"
    case .sleeping: "moon.fill"
    case .stopped: "circle"
    case .attention: "diamond.fill"
    }
  }
}

struct SiteUse: Identifiable {
  let id: String
  let service: ServiceModel?
  let reason: String
  let canBeRemoved: Bool
}

enum SiteNeed: Identifiable {
  case php(String)
  case program(SiteUse)
  case service(ServiceModel)
  case command(SiteCommand)

  var id: String {
    switch self {
    case .php(let line): "php-\(line)"
    case .program(let use): use.id
    case .service(let service): service.id
    case .command(let command): "command \(command.slug)"
    }
  }
}

struct SiteMark: View {
  let status: SiteStatus

  var body: some View {
    Image(systemName: status.symbol)
      .imageScale(.small)
      .foregroundStyle(
        status.level == .attention ? Color.orange : status.isUp ? Color.green : Color.secondary
      )
      .accessibilityLabel(status.text)
      .help(status.text)
  }
}

extension AppModel {
  private func canBeUsed(_ service: ServiceModel) -> Bool {
    [.cache, .database, .store].contains(service.kind.category) || service.kind == .mailpit
  }

  private func ports(namedBy site: Site) -> Set<Int> {
    let file = site.folder.appending(path: ".env").path
    let stamp =
      (try? FileManager.default.attributesOfItem(atPath: file))?[.modificationDate] as? Date
    if let known = namedPorts[file], known.stamp == stamp, known.values == site.environment {
      return known.ports
    }
    let ports = Connections.ports(namedBy: site)
    namedPorts[file] = (stamp, site.environment, ports)
    return ports
  }

  func uses(of site: Site) -> [SiteUse] {
    var found: [(id: String, reason: String)] = []
    if let link = site.database { found.append((link.server, localized("The site's database"))) }
    let ports = ports(namedBy: site)
    for service in services
    where canBeUsed(service) && ports.contains(service.port)
      && site.usesNot?.contains(service.id) != true
    {
      found.append(
        (service.id, localized("The site's .env file or values name port \(String(service.port))")))
    }
    found += (site.uses ?? []).map { ($0, localized("Added by you")) }
    var seen: Set<String> = []
    return found.filter { seen.insert($0.id).inserted }.map { entry in
      SiteUse(
        id: entry.id, service: services.first { $0.id == entry.id }, reason: entry.reason,
        canBeRemoved: entry.id != site.database?.server)
    }
  }

  func offer(forUse id: String) -> ServiceOffer? {
    offers.first {
      "\($0.kind.id)-\($0.kind.line(ofVersion: $0.entry.version))" == id
        || ($0.kind.hasOneLine && id.hasPrefix("\($0.kind.id)-"))
    }
  }

  func installUse(_ id: String, for site: Site) async {
    guard let offer = offer(forUse: id) else { return }
    await install(offer)
    selection = .site(site.name)
  }

  func servicesToAdd(to site: Site) -> [ServiceModel] {
    let used = Set(uses(of: site).map(\.id))
    return services.filter { canBeUsed($0) && !used.contains($0.id) }
  }

  func addUse(_ id: String, to site: Site) async {
    await change(site.name) { site in
      if site.usesNot?.contains(id) == true {
        site.usesNot?.removeAll { $0 == id }
        if site.usesNot?.isEmpty == true { site.usesNot = nil }
      } else {
        site.uses = (site.uses ?? []) + [id]
      }
    }
  }

  func removeUse(_ id: String, of site: Site) async {
    await change(site.name) { site in
      if site.uses?.contains(id) == true {
        site.uses?.removeAll { $0 == id }
        if site.uses?.isEmpty == true { site.uses = nil }
      } else {
        site.usesNot = (site.usesNot ?? []) + [id]
      }
    }
  }

  func title(ofUse id: String) -> String {
    if let title = offer(forUse: id)?.title { return title }
    guard let kind = Self.kinds.first(where: { id.hasPrefix("\($0.id)-") }) else { return id }
    return "\(kind.name) \(id.dropFirst(kind.id.count + 1))"
  }

  private func parts(of site: Site, _ uses: [SiteUse]) -> [ServiceModel] {
    let nginx = site.usesNginx ? services.first { $0.kind == .nginx } : nil
    return [webService, nginx].compactMap(\.self) + uses.compactMap(\.service)
  }

  // note: the one list of what keeps a site from answering, the first thing first: the site's
  // state, Home and the site's page read it. A stopped server counts once the site is started.
  func needs(of site: Site) -> [SiteNeed] {
    guard site.problem == nil, let webService else { return [] }
    let uses = uses(of: site)
    let parts = parts(of: site, uses)
    let isStarted = startedSites.contains(site.name) && webService.isRunning
    let ended = (site.commands ?? []).filter { command in
      let state = commandStates[WebServer.commandID(site, command)]
      guard isStarted, command.isOn, case .exited? = state else { return false }
      return true
    }
    let stopped = parts.filter {
      isStarted && !startingSites.contains(site.name) && !$0.isRunning && !$0.needsAttention
    }
    return (site.php.map { phpLines.contains($0) ? [] : [.php($0)] } ?? [])
      + uses.filter { $0.service == nil }.map { .program($0) }
      + parts.filter(\.needsAttention).map { .service($0) } + ended.map { .command($0) }
      + stopped.map { .service($0) }
  }

  func status(of site: Site) -> SiteStatus {
    if site.problem != nil { return SiteStatus(level: .attention, text: localized("Not served")) }
    guard let webService else { return SiteStatus(level: .stopped, text: localized("Stopped")) }
    let need = needs(of: site).first
    switch need {
    case .php(let line)?:
      return SiteStatus(
        level: .attention, text: localized("Uses \("PHP \(line)"), which is not installed"))
    case .program(let use)?:
      return SiteStatus(
        level: .attention, text: localized("Uses \(title(ofUse: use.id)), which is not installed"))
    case .service(let part)? where part.needsAttention:
      return SiteStatus(
        level: .attention, text: localized("\(part.title): \(part.status)"), isOfServer: true)
    case .command(let command)?:
      return SiteStatus(
        level: .attention, text: trouble(of: command, in: site))
    default: break
    }
    let isWanted = startedSites.contains(site.name)
    let isStarted = isWanted && webService.isRunning
    let isStarting =
      startingSites.contains(site.name)
      || (isWanted
        && parts(of: site, uses(of: site)).contains {
          if case .starting = $0.state { true } else { false }
        })
      || (isStarted
        && (site.commands ?? []).contains {
          if $0.isOn, case .starting? = commandStates[WebServer.commandID(site, $0)] {
            true
          } else {
            false
          }
        })
    if isStarting { return SiteStatus(level: .starting, text: localized("Starting…")) }
    if !isStarted {
      return isAsleep(site)
        ? SiteStatus(level: .sleeping, text: localized("Sleeping: starts at the first request"))
        : SiteStatus(level: .stopped, text: localized("Stopped"))
    }
    if case .service(let part)? = need {
      return SiteStatus(
        level: .stopped, text: localized("Stopped: \(part.title) is not running"))
    }
    return SiteStatus(level: .running, text: localized("Running"))
  }

  func needsOnly(_ running: [ServiceModel], _ site: Site) -> Bool {
    !(site.commands ?? []).contains(where: \.isOn)
      && uses(of: site).allSatisfy { use in running.contains { $0 === use.service } }
  }

  // note: an update, another port or an install replaces the web server while a site waits for its
  // services; to start the earlier one then ended the new one, whose PID file is the same.
  private func isWebServerUp() async -> Bool {
    while let web = webService {
      while replacing.contains(web.id) { try? await Task.sleep(for: .milliseconds(50)) }
      guard web === webService else { continue }
      let isServed = await isUp(web)
      if isServed || (web === webService && !replacing.contains(web.id)) { return isServed }
    }
    return false
  }

  @discardableResult func start(_ site: Site) async -> Bool {
    await allStop?.value
    guard site.problem == nil, webService != nil, !startingSites.contains(site.name)
    else { return false }
    let name = site.name
    startingSites.insert(name)
    let coming = uses(of: site).compactMap(\.service).map { service in
      Task {
        if service.isRunning {
          if !service.startedFor.isEmpty { service.startedFor.insert(name) }
        } else if await isUp(service) {
          service.startedFor = [name]
        }
      }
    }
    for one in coming { await one.value }
    let isServed = await isWebServerUp()
    if isServed {
      if site.usesNginx, let nginx = services.first(where: { $0.kind == .nginx }) {
        _ = await isUp(nginx)
      }
      startedSites.insert(name)
      heldSites.remove(name)
      awakeSince[name] = .now
      await web?.hold(heldSites)
      await web?.start(onlySitesNamed: startedSites)
      if let port = site.proxy, (site.commands ?? []).contains(where: \.isOn) {
        for _ in 0..<150 where !stopsAsked.contains(name) && !somethingListens(on: port) {
          try? await Task.sleep(for: .milliseconds(100))
        }
      }
    }
    startingSites.remove(name)
    let commands = (site.commands ?? []).filter(\.isOn).map { WebServer.commandID(site, $0) }
    let isComing = {
      commands.contains { id in
        switch self.commandStates[id] {
        case nil, .stopped?, .starting?: true
        default: false
        }
      }
    }
    for _ in 0..<50 where isServed && isComing() {
      try? await Task.sleep(for: .milliseconds(100))
    }
    return status(of: site).level == .running
  }

  func stop(_ site: Site, toSleep: Bool = false) async {
    await closePublicLink(for: site.name)
    startedSites.remove(site.name)
    if !toSleep, site.sleeps == true { heldSites.insert(site.name) }
    await web?.hold(heldSites)
    await web?.start(onlySitesNamed: startedSites)
    for service in uses(of: site).compactMap(\.service)
    where service.startedFor.contains(site.name) {
      service.startedFor.remove(site.name)
      if service.startedFor.isEmpty { await service.stop() }
    }
  }

  func toggle(_ site: Site) async {
    if status(of: site).isUp { await stop(site) } else { await start(site) }
  }

  @discardableResult func open(_ site: Site) async -> Bool {
    if status(of: site).level != .running { await start(site) }
    guard webService?.isRunning == true, let address = address(of: site) else { return false }
    return OpenIn.browse(address)
  }
}

struct SiteStartButton: View {
  let model: AppModel
  let site: Site

  var body: some View {
    let status = model.status(of: site)
    Button(status.isUp ? "Stop" : "Start", systemImage: status.isUp ? "stop.fill" : "play.fill") {
      Task { await model.toggle(site) }
    }
    .disabled(status.level == .starting || site.problem != nil)
    .help(
      status.isUp
        ? "Stop this site's commands and the services only it started"
        : "Start what this site uses"
    )
    .accessibilityLabel(status.isUp ? "Stop \(site.label)" : "Start \(site.label)")
  }
}
