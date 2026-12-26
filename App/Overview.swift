import Core
import Foundation

struct Trouble: Identifiable, Equatable {
  let id: String
  let title: String
  let text: String
  let shown: Selection?
  var level = Level.fault

  // note: a fault is broken, or stopped and should run; an advice works and deserves a look.
  enum Level { case fault, advice }
}

// note: what Home, the menu bar menu and its icon say alike. A site whose only trouble is a
// server's is not listed: the server is. A trouble without a page is a setup check.
extension AppModel {
  var troubles: [Trouble] {
    let ofServices = services.filter(\.needsAttention).map {
      Trouble(id: "service \($0.id)", title: $0.title, text: $0.status, shown: .service($0.id))
    }
    let ofSites = sites.compactMap { site -> Trouble? in
      let status = status(of: site)
      guard status.level == .attention, !status.isOfServer else { return nil }
      return Trouble(
        id: "site \(site.name)", title: site.label, text: site.problem ?? status.text,
        shown: .site(site.name))
    }
    let ofChecks = setupChecks.filter(\.needsAttention).map {
      Trouble(
        id: "check \($0.id)", title: $0.title, text: $0.state, shown: nil,
        level: $0.isAdvice ? .advice : .fault)
    }
    let ofDebug = openToOthers.filter {
      Connections.values(inEnvOf: $0.folder)["APP_DEBUG"]?.lowercased() == "true"
    }.map {
      Trouble(
        id: "debug \($0.name)", title: $0.label,
        text: localized("Open to others with APP_DEBUG=true: its error pages show code and values"),
        shown: .site($0.name), level: .advice)
    }
    return ofServices + ofSites + ofDebug + ofChecks
  }

  var faults: [Trouble] { troubles.filter { $0.level == .fault } }
  var advices: [Trouble] { troubles.filter { $0.level == .advice } }

  // note: the menu bar's drawing is lit while any service runs and carries a badge only for a
  // fault; the item's name says both for a screen reader.
  var menuBarImage: String {
    "menu-bar" + (running.isEmpty ? "-idle" : "") + (faults.isEmpty ? "" : "-attention")
  }

  var menuBarTitle: String {
    let count = faults.count
    return [
      appName, running.isEmpty ? localized("nothing is running") : nil,
      count == 0
        ? nil
        : count == 1
          ? localized("1 thing needs attention")
          : localized("\(count) things need attention"),
    ].compactMap { $0 }.joined(separator: ", ")
  }

  var openToOthers: [Site] { sites.filter { $0.isShared || publicLinks[$0.name] != nil } }

  var runningSummary: String {
    let siteCount = sites.filter { status(of: $0).level == .running }.count
    let serviceCount = running.count
    return switch (siteCount, serviceCount) {
    case (0, 0): localized("Nothing is running")
    case (1, 0): localized("1 site running")
    case (_, 0): localized("\(siteCount) sites running")
    case (0, 1): localized("1 service running")
    case (0, _): localized("\(serviceCount) services running")
    case (1, 1): localized("1 site and 1 service running")
    case (1, _): localized("1 site and \(serviceCount) services running")
    case (_, 1): localized("\(siteCount) sites and 1 service running")
    default: localized("\(siteCount) sites and \(serviceCount) services running")
    }
  }

  func byNeed(_ sites: [Site], asked: [String: Date]) -> [(Site, SiteStatus)] {
    let rank = SiteStatus.Level.byNeed
    let key = { (site: Site, status: SiteStatus) in
      (
        rank.firstIndex(of: status.level) ?? 0,
        -(asked[site.name]?.timeIntervalSinceReferenceDate ?? 0), site.label.lowercased()
      )
    }
    return sites.map { ($0, status(of: $0)) }.sorted { key($0.0, $0.1) < key($1.0, $1.1) }
  }

  func requestTimes() async -> [String: Date] {
    let (folder, names) = (logFolder, sites.map(\.name))
    return await Task.detached {
      names.reduce(into: [:]) { times, name in
        times[name] = try? folder.appending(path: "site-\(name)-access.log")
          .resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
      }
    }.value
  }
}
