import Core
import Foundation

// note: a site with "Sleep when unused" is stopped after `sleepAfter` without a request and
// started again by the next one. A request counts when it reaches the site's access
// log or the log of one of its branches; a site with a public link open does not sleep; a
// site the person stopped by hand stays stopped until it is started by hand.
extension AppModel {
  func isAsleep(_ site: Site) -> Bool {
    site.sleeps == true && waker != nil && webService?.isRunning == true
      && !startedSites.contains(site.name) && !heldSites.contains(site.name)
  }

  func wake(_ host: String) async -> Bool {
    let found = sites.first { $0.names.contains(host) || host.hasSuffix(".\($0.address)") }
    guard let site = found, site.sleeps == true, !heldSites.contains(site.name) else {
      return false
    }
    if let waking = wakingSites[site.name] { return await waking.value }
    if startedSites.contains(site.name) { return true }
    let waking = Task {
      await start(site)
      return startedSites.contains(site.name)
    }
    wakingSites[site.name] = waking
    let isAwake = await waking.value
    wakingSites[site.name] = nil
    return isAwake
  }

  func sleepIdleSites() async {
    for site in sites
    where site.sleeps == true && startedSites.contains(site.name)
      && !startingSites.contains(site.name) && publicLinks[site.name] == nil
    {
      guard let since = awakeSince[site.name] else {
        awakeSince[site.name] = .now
        continue
      }
      let taken = Set(sites.flatMap(\.names))
      let asked = ([site] + Worktrees.sites(of: site, taken: taken)).compactMap {
        let log = locations.logs.appending(path: "site-\($0.name)-access.log")
        return try? log.resourceValues(forKeys: [.contentModificationDateKey])
          .contentModificationDate
      }
      if Date.now.timeIntervalSince(max(since, asked.max() ?? since)) >= sleepAfter {
        await stop(site, toSleep: true)
      }
    }
  }
}
