import AppKit
import Core
import SwiftUI

struct BuildFiles: Identifiable, Hashable {
  let site: String
  let item: Leftover

  var id: String { item.id }
}

struct RemovedRow: Identifiable, Hashable {
  let site: RemovedSite
  var bytes: Int?
  var built: [Leftover] = []
  var hasDatabase = false

  var id: String { site.id }
}

private func shown(_ folder: URL) -> String {
  (folder.path(percentEncoded: false) as NSString).abbreviatingWithTildeInPath
}

private func sized(_ bytes: Int) -> String { bytes.formatted(.byteCount(style: .file)) }

extension AppModel {
  private var removedStore: RemovedSites {
    RemovedSites(file: locations.root.appending(path: "removed-sites.json"))
  }

  private func sites(in folder: URL) -> [Site] {
    sites.filter { $0.folder.standardizedFileURL.path == folder.standardizedFileURL.path }
  }

  func runningSites(in folder: URL) -> [Site] {
    sites(in: folder).filter { status(of: $0).isUp }
  }

  func server(of row: RemovedRow) -> ServiceModel? {
    databaseServers.first { $0.id == row.site.database?.server }
  }

  // note: branch sites are not walked: a worktree's build files show in Finder only.
  func measure() async {
    isMeasuring = true
    defer { isMeasuring = false }
    var served: [(label: String, folder: URL)] = []
    for site in sites
    where !served.contains(where: { $0.folder.path == site.folder.standardizedFileURL.path }) {
      served.append((site.label, site.folder.standardizedFileURL))
    }
    let gone = removedStore.all().filter { sites(in: $0.folder).isEmpty }
    let home = agentHome
    (buildFiles, caches, removedSites) = await Task.detached { [served] in
      (
        served.flatMap { site in
          Maintenance.measured(Maintenance.buildFolders(in: site.folder)).map {
            BuildFiles(site: site.label, item: $0)
          }
        },
        Maintenance.measured(Maintenance.caches(in: home)),
        gone.map { site in
          RemovedRow(
            site: site,
            bytes: FileManager.default.fileExists(atPath: site.folder.path)
              ? Locations.size(of: site.folder) : nil,
            built: Maintenance.measured(Maintenance.buildFolders(in: site.folder)))
        }
      )
    }.value
    for index in removedSites.indices {
      removedSites[index].hasDatabase = await keepsDatabase(removedSites[index])
    }
  }

  // note: a stopped server cannot be asked, so its database counts as still there.
  private func keepsDatabase(_ row: RemovedRow) async -> Bool {
    guard let named = row.site.database, let server = server(of: row),
      !sites.contains(where: { $0.database == named })
    else { return false }
    guard server.isRunning else { return true }
    await server.refreshDatabases()
    return server.databases.contains(named.name)
  }

  func clear(_ item: Leftover) async {
    for site in runningSites(in: item.root) { await stop(site) }
    do {
      try await Task.detached { try Maintenance.clear(item) }.value
      maintenanceFailure = nil
    } catch {
      maintenanceFailure = error.localizedDescription
      return
    }
    buildFiles.removeAll { $0.id == item.id }
    caches.removeAll { $0.id == item.id }
    for index in removedSites.indices where removedSites[index].built.contains(item) {
      removedSites[index].built.removeAll { $0 == item }
      removedSites[index].bytes = removedSites[index].bytes.map { max(0, $0 - item.bytes) }
    }
  }

  func record(removed site: Site) {
    guard sites(in: site.folder).isEmpty else { return }
    let earlier = removedStore.all().filter {
      $0.folder.standardizedFileURL.path != site.folder.standardizedFileURL.path
    }
    let now = RemovedSite(
      name: site.label, folder: site.folder, removed: .now, database: site.database)
    try? removedStore.save(Array(([now] + earlier).prefix(30)))
  }

  // note: a folder that holds the home folder, the app's data, the projects folder or a
  // site that is still served is never moved.
  func moveToTrash(_ row: RemovedRow) {
    let path = row.site.folder.standardizedFileURL.path
    let projects = defaults.string(forKey: "projectsFolder").map { [URL(filePath: $0)] } ?? []
    let needed = [URL.homeDirectory, agentHome, locations.root] + projects + sites.map(\.folder)
    guard !needed.contains(where: { ($0.standardizedFileURL.path + "/").hasPrefix(path + "/") })
    else {
      maintenanceFailure = localized(
        "\(path) holds folders that are still used. Move it in Finder.")
      return
    }
    do {
      try movesToTrash(row.site.folder)
      maintenanceFailure = nil
    } catch {
      maintenanceFailure = error.localizedDescription
      return
    }
    if let index = removedSites.firstIndex(where: { $0.id == row.id }) {
      (removedSites[index].bytes, removedSites[index].built) = (nil, [])
    }
  }

  func deleteDatabase(of row: RemovedRow) async {
    guard let named = row.site.database, let server = server(of: row) else { return }
    await server.deleteDatabase(named.name)
    maintenanceFailure = server.databaseFailure
    if let index = removedSites.firstIndex(where: { $0.id == row.id }) {
      removedSites[index].hasDatabase = server.databases.contains(named.name)
    }
  }

  func owner(of item: Leftover) -> String? {
    buildFiles.first { $0.id == item.id }?.site
      ?? removedSites.first { $0.built.contains(item) }?.site.name
  }

  func warning(clearing item: Leftover) -> String {
    let what = localized(
      """
      \(shown(item.folder)) (\(sized(item.bytes))) is deleted at once. It is not moved to the \
      Trash, so it cannot be put back from there.
      """)
    guard owner(of: item) != nil else {
      return localized(
        """
        \(what) Every project on this Mac that uses it, also those \(appName) does not serve, \
        downloads or builds again what it needs at its next build: that needs the internet \
        and takes longer than usual. Do not clear it while a build is running.
        """)
    }
    let running = runningSites(in: item.root).map(\.label).joined(separator: ", ")
    let whole = localized("\(what) Your own code is not touched. \(item.again)")
    return running.isEmpty
      ? whole : localized("\(whole) \(running) is running and is stopped first.")
  }

  func warning(trashing row: RemovedRow) -> String {
    let whole = localized(
      """
      The whole project folder \(shown(row.site.folder)) (\(sized(row.bytes ?? 0))) goes into \
      the Trash: your code and every other file in it. You can put it back from the Trash \
      until you empty it.
      """)
    return row.hasDatabase
      ? localized("\(whole) The database \(row.site.database?.name ?? "") is not touched.")
      : whole
  }

  func warning(deleting row: RemovedRow) -> String {
    let (name, server) = (
      row.site.database?.name ?? "", server(of: row)?.title ?? localized("its server")
    )
    return localized(
      """
      The database \(name) on \(server) is deleted with all its tables and data. A backup \
      is saved first and stays in the Backups folder; if the backup fails, nothing is \
      deleted. To bring the database back, create one named \(name) on \(server) and \
      restore the backup. Anything else that still uses this database stops working.
      """)
  }

  func forget(_ row: RemovedRow) {
    try? removedStore.save(removedStore.all().filter { $0.id != row.id })
    removedSites.removeAll { $0.id == row.id }
  }
}

struct MaintenanceView: View {
  static let tile = Tile(mark: "", symbol: "wrench.adjustable")

  let model: AppModel
  @Environment(\.openSettings) private var openSettings
  @State private var clearing: Leftover?
  @State private var trashing: RemovedRow?
  @State private var deleting: RemovedRow?

  private var status: String {
    let bytes = (model.buildFiles.map(\.item.bytes) + model.caches.map(\.bytes)).reduce(0, +)
    return model.isMeasuring
      ? localized("Measuring…")
      : bytes == 0
        ? localized("Nothing to clear")
        : localized("\(sized(bytes)) in build files and caches")
  }

  var body: some View {
    Page(
      title: localized("Maintenance"),
      summary: localized("What builds, languages and removed sites left on this Mac"),
      status: status, tile: Self.tile
    ) {
      if let failure = model.maintenanceFailure {
        Section { Label(failure, systemImage: "exclamationmark.triangle") }
      }
      Section {
        ForEach(model.buildFiles) { files in
          row("\(files.site): \(files.item.title)", files.item.again, files.item)
        }
        if model.buildFiles.isEmpty {
          nothing(localized("No build files in your sites' folders."))
        }
      } header: {
        Text("Build Files of Your Sites")
      } footer: {
        Text(
          """
          Clear deletes a folder at once, not into the Trash, and stops the site if it runs. \
          Your own code is not touched, and each row says what brings the folder back.
          """)
      }
      Section {
        ForEach(model.caches) { row($0.title, shown($0.folder), $0) }
        if model.caches.isEmpty {
          nothing(localized("No cache of a language in your home folder."))
        }
      } header: {
        Text("Caches of the Languages")
      } footer: {
        Text(
          """
          They are in your home folder and serve every project on this Mac, also those \
          \(appName) does not serve. What is cleared is downloaded or built again at a \
          project's next build, which needs the internet and takes longer than usual.
          """)
      }
    } trailing: {
      ForEach(model.removedSites) { removed in
        Section {
          card(of: removed)
        } header: {
          if removed.id == model.removedSites.first?.id { Text("Removed Sites") }
        } footer: {
          if removed.id == model.removedSites.last?.id {
            Text(
              """
              Remove Site only stops serving a site: its folder and its database stay until \
              you clear them here. Remove from List takes a site off this list and deletes nothing.
              """)
          }
        }
      }
      if model.removedSites.isEmpty {
        Section("Removed Sites") {
          nothing(localized("A site you remove is listed here with what it left behind."))
        }
      }
      Section("Options") {
        LabeledContent {
          Button("Storage…") {
            model.settingsTab = .storage
            openSettings()
            NSApp.activate()
          }
        } label: {
          Text("Data and backups")
          Text("What \(appName) itself keeps on this Mac.")
        }
      }
    }
    .pageToolbar {
      Button("Measure Again", systemImage: "arrow.clockwise") { Task { await model.measure() } }
        .disabled(model.isMeasuring)
    }
    .task { await model.measure() }
    .confirmationDialog(
      clearing.map { item in
        model.owner(of: item).map { localized("Clear \(item.title) of \($0)?") }
          ?? localized("Clear \(item.title)?")
      } ?? "", isPresented: shows($clearing), presenting: clearing
    ) { item in
      Button("Clear", role: .destructive) { Task { await model.clear(item) } }
    } message: { item in
      Text(model.warning(clearing: item))
    }
    .confirmationDialog(
      "Move \(trashing?.site.folder.lastPathComponent ?? "") to the Trash?",
      isPresented: shows($trashing), presenting: trashing
    ) { removed in
      Button("Move to Trash", role: .destructive) { model.moveToTrash(removed) }
    } message: { removed in
      Text(model.warning(trashing: removed))
    }
    .confirmationDialog(
      "Delete the database \(deleting?.site.database?.name ?? "")?",
      isPresented: shows($deleting), presenting: deleting
    ) { removed in
      Button("Delete Database", role: .destructive) {
        Task { await model.deleteDatabase(of: removed) }
      }
    } message: { removed in
      Text(model.warning(deleting: removed))
    }
  }

  @ViewBuilder private func card(of removed: RemovedRow) -> some View {
    LabeledContent {
      Button("Remove from List") { model.forget(removed) }
        .accessibilityLabel("Remove \(removed.site.name) from the list")
        .help("Take this site off the list. Nothing is deleted.")
    } label: {
      Text(removed.site.name)
      Text("Removed \(removed.site.removed.formatted(date: .abbreviated, time: .shortened))")
    }
    LabeledContent {
      if let bytes = removed.bytes {
        Text(sized(bytes))
        Button("Show in Finder") {
          NSWorkspace.shared.activateFileViewerSelecting([removed.site.folder])
        }
        .accessibilityLabel("Show the folder of \(removed.site.name) in Finder")
        Button("Move to Trash…") { trashing = removed }
          .accessibilityLabel("Move the folder of \(removed.site.name) to the Trash")
      } else {
        Text("No longer there").foregroundStyle(.secondary)
      }
    } label: {
      Text("Folder")
      Text(shown(removed.site.folder))
    }
    ForEach(removed.built) { row($0.title, $0.again, $0) }
    if removed.hasDatabase, let named = removed.site.database,
      let server = model.server(of: removed)
    {
      LabeledContent {
        Button("Details") { model.selection = .service(server.id) }
          .accessibilityLabel("Details of \(server.title)")
        Button("Delete…") { deleting = removed }
          .disabled(!server.isRunning)
          .accessibilityLabel("Delete the database \(named.name)")
      } label: {
        Text("Database \(named.name)")
        Text(
          server.isRunning
            ? "On \(server.title), not removed with the site."
            : "On \(server.title). Start it to delete the database.")
      }
    }
  }

  private func row(_ title: String, _ detail: String, _ item: Leftover) -> some View {
    LabeledContent {
      Text(sized(item.bytes))
      Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.folder]) }
        .accessibilityLabel("Show \(title) in Finder")
      Button("Clear…") { clearing = item }.accessibilityLabel("Clear \(title)")
    } label: {
      Text(title)
      Text(detail)
    }
  }

  private func nothing(_ text: String) -> some View {
    Text(model.isMeasuring ? localized("Measuring…") : text).foregroundStyle(.secondary)
  }

  private func shows<Value>(_ value: Binding<Value?>) -> Binding<Bool> {
    Binding(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
  }
}
