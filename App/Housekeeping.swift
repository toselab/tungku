import Core
import Foundation

extension AppModel {
  // note: one loop for what the app looks at by itself: new folders in the projects folder
  // and git worktrees. Five seconds is short enough to feel "at once" and costs one folder listing. The
  // tests call the parts themselves.
  func watch() async {
    var served: Bool?
    await checkSetup()
    while !Task.isCancelled {
      if webService?.isRunning != served {
        served = webService?.isRunning
        await checkSetup()
      }
      let asked = await requestTimes()
      if asked != lastAsked { lastAsked = asked }
      try? await Task.sleep(for: .seconds(5))
      await addNewProjectFolders()
      await followWorktrees()
      await sleepIdleSites()
      await collectRequests()
      await followList()
    }
  }

  // note: the hosted list is read again every six hours, and five minutes after a try that
  // failed; a list folder given at the start is never replaced.
  func followList() async {
    guard let listAddress, let catalog, listChecked.distance(to: .now) > 6 * 3600 else { return }
    let isRead = (try? await catalog.refresh(from: listAddress, signedBy: listKey)) != nil
    listChecked = isRead ? .now : .now - (6 * 3600 - 300)
    if isRead { listChanges += 1 }
  }

  // note: a worktree that was added or removed changes what the web server serves.
  func followWorktrees() async {
    let now = sites.flatMap { site in
      Worktrees.list(of: site.folder).map { "\(site.name) \($0.branch) \($0.folder.path)" }
    }
    guard now != worktreesSeen else { return }
    worktreesSeen = now
    try? await web?.apply()
  }

  private var projectFolders: [URL] {
    guard let path = defaults.string(forKey: "projectsFolder"), !path.isEmpty else { return [] }
    let found = try? FileManager.default.contentsOfDirectory(
      at: URL(filePath: path), includingPropertiesForKeys: [.isDirectoryKey],
      options: [.skipsHiddenFiles])
    return (found ?? []).filter {
      (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
    }
  }

  var addsProjectFolders: Bool { defaults.bool(forKey: "addsProjectFolders") }

  // note: the folders that are there when the switch is turned on are not added: only one that
  // appears later is. A folder stays "seen" while it exists, so a site the person removed does
  // not come back.
  func setAddsProjectFolders(_ isOn: Bool) {
    defaults.set(isOn, forKey: "addsProjectFolders")
    defaults.set(
      isOn ? projectFolders.map(\.lastPathComponent) : nil, forKey: "projectFoldersSeen")
  }

  func addNewProjectFolders() async {
    guard addsProjectFolders, webService != nil else { return }
    let folders = projectFolders
    var seen = Set(defaults.stringArray(forKey: "projectFoldersSeen") ?? [])
      .intersection(folders.map(\.lastPathComponent))
    let path = { (folder: URL) in folder.resolvingSymlinksInPath().path }
    for folder in folders where !seen.contains(folder.lastPathComponent) {
      let suggested = suggestion(for: folder)
      let isServed =
        suggested.php != nil || suggested.webRoot != nil || suggested.proxy != nil
        || FileManager.default.fileExists(atPath: folder.appending(path: "index.html").path)
      let isSite = sites.contains { path($0.folder) == path(folder) }
      guard isSite || (isServed && suggested.problem == nil) else { continue }
      seen.insert(folder.lastPathComponent)
      guard !isSite, !sites.contains(where: { $0.name == suggested.name }),
        !Site.keptNames.contains(suggested.name)
      else { continue }
      let shown = selection
      if await addSite(suggested, starting: suggested.proxy == nil) { selection = shown }
    }
    defaults.set(seen.sorted(), forKey: "projectFoldersSeen")
  }
}
