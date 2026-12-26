import Core
import SwiftUI

// note: Home answers three things on one screen: what runs, what is wrong, what is open to
// others. The full lists are the section pages'; a stopped site or server is behind one row
// here, or found with the filter.
struct HomeView: View {
  let model: AppModel
  @Environment(\.openSettings) private var openSettings
  @AppStorage("backsUpDaily", store: AppModel.settings) private var backsUpDaily = false
  @State private var filter = ""
  @State private var lastAsked: [String: Date] = [:]
  @State private var errors: [LogLine] = []
  @State private var updates: [ProgramUpdate] = []
  @State private var lastBackup: Date?

  private var tools: [ToolRow] { model.toolRows.filter(\.isInstalled) }
  private var isServing: Bool { model.webService?.isRunning == true }
  private var open: [Site] { model.openToOthers }
  private var servers: [ServiceModel] {
    model.servers.filter { $0.isRunning || $0.isChanging || $0.needsAttention }
  }
  private var attention: Int { model.faults.count }

  var body: some View {
    let ordered = model.byNeed(model.sites, asked: lastAsked)
    let states = ordered.map(\.1)
    let sites = shown(ordered)
    let faults = model.faults.filter { $0.shown != nil }
    let advices = model.advices.filter { $0.shown != nil }
    Page(
      title: appName,
      summary: attention == 0
        ? localized("Nothing needs attention")
        : attention == 1
          ? localized("1 thing needs attention")
          : localized("\(attention) things need attention"),
      status: open.isEmpty
        ? nil
        : open.count == 1
          ? localized("1 site is open to others")
          : localized("\(open.count) sites are open to others"),
      tile: Tile(mark: "", symbol: "house", tint: .blue)
    ) {
      Section {
        HStack(spacing: 0) {
          count(
            states.filter { $0.level == .running }.count, of: states.count,
            states.count == 1 ? "site running" : "sites running")
          Divider()
          count(
            model.servers.filter(\.isRunning).count, of: model.servers.count,
            model.servers.count == 1 ? "server running" : "servers running")
        }
      }
      Section {
        LabeledContent {
          Button("Open Guide") { model.openGuide() }
        } label: {
          Text("Guide")
          Text("How to add a site of each kind, and how to use \(appName).")
        }
      }
      if !faults.isEmpty { Section("Needs Attention") { rows(of: faults) } }
      SetupChecks(model: model, showsFailedOnly: true)
      if !advices.isEmpty { Section("Worth a Look") { rows(of: advices) } }
      if !open.isEmpty {
        Section {
          ForEach(open, id: \.name) { site in
            let link = model.publicLinks[site.name]
            LabeledContent {
              if site.isShared {
                Button("Stop Sharing") {
                  Task { await model.change(site.name) { $0.shared = nil } }
                }
                .accessibilityLabel("Stop sharing \(site.label)")
              }
              if link != nil {
                Button("Close Link") {
                  Task { await model.closePublicLink(for: site.name) }
                }
                .accessibilityLabel("Close the public link of \(site.label)")
              }
              page(of: site.label, .site(site.name))
            } label: {
              TileLabel(title: site.label, tile: model.tile(of: site))
              Text(words(ofOpen: site, link))
            }
          }
        } header: {
          Text("Open to Others")
        } footer: {
          Text("A shared site answers devices on this network; a public link, anyone who has it.")
        }
      }
      Section {
        ForEach(sites, id: \.0.id) { site, status in
          LabeledContent {
            SiteMark(status: status)
            SiteStartButton(model: model, site: site).labelStyle(.titleOnly)
            Button("Open") {
              Task { await model.open(site) }
            }
            .disabled(site.problem != nil || model.webService == nil)
            .help("Open \(site.address) in the browser")
            .accessibilityLabel("Open \(site.label) in the browser")
            page(of: site.label, .site(site.name))
          } label: {
            TileLabel(title: site.label, tile: model.tile(of: site))
            Text(site.problem ?? words(of: site, status))
          }
        }
        if model.sites.isEmpty {
          nothing("No site yet", "New Site…") { model.isAddingSite = true }
            .disabled(model.webService == nil)
        } else if !filter.isEmpty {
          if sites.isEmpty { Text("No site matches").foregroundStyle(.secondary) }
        } else if sites.count < model.sites.count {
          let rest = model.sites.count - sites.count
          nothing(sites.isEmpty ? "\(rest) stopped" : "\(rest) more stopped", "All Sites") {
            model.selection = .section(.sites)
          }
        }
      } header: {
        HStack {
          Text("Sites")
          Spacer()
          if model.sites.count >= 10 {
            TextField("Filter the sites", text: $filter, prompt: Text("Filter"))
              .textFieldStyle(.roundedBorder).labelsHidden().frame(maxWidth: 180)
          }
        }
      }
    } trailing: {
      Section("Servers") {
        ForEach(servers) { service in
          LabeledContent {
            StateMark(service: service)
            if isServing, service.isRunning, service.database?.isSQL == true,
              model.webTool(.adminer) != nil
            {
              Button("Adminer") {
                Task { await model.adminerLink(for: service).map { _ = OpenIn.browse($0) } }
              }
              .help("Open this server's databases in Adminer")
              .accessibilityLabel("Open \(service.title) in Adminer")
            }
            Button(service.isRunning ? "Stop" : "Start") {
              Task { await service.toggle() }
            }
            .disabled(service.isChanging)
            .accessibilityLabel(
              service.isRunning ? "Stop \(service.title)" : "Start \(service.title)")
            page(of: service.title, .service(service.id))
          } label: {
            TileLabel(title: service.title, tile: Tile(service.kind))
            Text(service.status)
          }
        }
        if model.servers.isEmpty {
          nothing("No service yet", "Add Service…") { model.adding = .service }
        } else if servers.count < model.servers.count {
          let rest = model.servers.count - servers.count
          nothing(servers.isEmpty ? "\(rest) stopped" : "\(rest) more stopped", "All Services") {
            model.selection = .section(.services)
          }
        }
      }
      if !errors.isEmpty {
        Section {
          ForEach(Array(errors.enumerated()), id: \.offset) { _, line in
            Text(line.text).font(.callout.monospaced()).lineLimit(2).textSelection(.enabled)
          }
        } header: {
          HStack {
            Text("Errors of the Last Day")
            Spacer()
            Button("Logs") { model.selection = .logs }
          }
        }
      }
      Section {
        LabeledContent {
          if !updates.isEmpty {
            Menu("Show") {
              ForEach(updates) { update in
                Button(update.title) { model.selection = update.shown }
              }
            }
            .fixedSize()
            .help("Show the page of a program with an update")
            Button("Update All") {
              Task {
                await model.installUpdates()
                updates = model.updates
              }
            }
            .disabled(!model.installing.isEmpty)
          }
        } label: {
          Text("Updates")
          Text(
            updates.isEmpty
              ? localized("No newer version in the list.")
              : updates.map(\.title).formatted())
        }
        LabeledContent {
          Button("Settings…") { show(.general) }
            .accessibilityLabel("Backups in Settings")
        } label: {
          Text("Backups")
          Text(
            [
              backsUpDaily
                ? localized("Every database is backed up once a day.")
                : localized("Daily backups are off."),
              lastBackup.map {
                localized("Newest backup: \($0.formatted(.relative(presentation: .named))).")
              } ?? localized("No backup yet."),
            ].joined(separator: " "))
        }
        if !tools.isEmpty {
          LabeledContent {
            Menu("Open") {
              ForEach(tools) { tool in
                Button(tool.kind.name) {
                  Task { await page(of: tool).map { _ = OpenIn.browse($0) } }
                }
              }
            }
            .fixedSize()
            .disabled(model.webService == nil)
            .accessibilityLabel("Open a tool in the browser")
          } label: {
            Text("Tools")
            Text(tools.map(\.kind.name).formatted())
          }
        }
      }
    }
    .pageToolbar {
      Button("Start All", systemImage: "play.fill") {
        Task { await model.startAll() }
      }
      .disabled(model.running.count == model.services.count)
      Button("Stop All", systemImage: "stop.fill") {
        Task { await model.stopAll() }
      }
      .disabled(model.running.isEmpty)
    }
    .task(id: model.webService?.isRunning) { await model.checkSetup() }
    .task {
      lastAsked = await model.requestTimes()
      while !Task.isCancelled {
        await refresh()
        try? await Task.sleep(for: .seconds(10))
      }
    }
  }

  // note: the order is taken once when Home appears, so a row does not move under the
  // pointer while requests come in.
  private func shown(_ all: [(Site, SiteStatus)]) -> [(Site, SiteStatus)] {
    filter.isEmpty
      ? all.filter { $0.1.level != .stopped }
      : all.filter {
        $0.0.label.localizedCaseInsensitiveContains(filter)
          || $0.0.address.localizedCaseInsensitiveContains(filter)
      }
  }

  private func refresh() async {
    let sources = model.logSources
    let found = await Task.detached {
      LogsView.merged(sources, count: 3, least: .error, since: .now - 86400).lines
    }.value
    if found != errors { errors = found }
    let newer = model.updates
    if newer != updates { updates = newer }
    let newest = await model.newestBackup()
    if newest != lastBackup { lastBackup = newest }
  }

  private func page(of tool: ToolRow) async -> URL? {
    if let service = tool.service { return await model.page(of: service) }
    return tool.kind == .phpMyAdmin
      ? await model.phpMyAdminLink() : await model.address(ofTool: tool.kind)
  }

  private func words(ofOpen site: Site, _ link: PublicLinkState?) -> String {
    [
      site.isShared ? localized("Shared on the local network") : nil,
      link.map {
        $0.failure ?? $0.address.map { localized("Public link at \($0.absoluteString)") }
          ?? localized("Public link is opening…")
      },
    ].compactMap { $0 }.joined(separator: " · ")
  }

  private func words(of site: Site, _ status: SiteStatus) -> String {
    let kind =
      site.proxy.map { localized("App on port \(String($0))") }
      ?? site.php.map { localized("PHP \($0) on \(model.server(of: site) ?? "Apache")") }
      ?? localized("Files")
    let address = model.address(of: site)?.absoluteString.replacing("https://", with: "")
    return [status.level == .running ? nil : status.text, address ?? site.address, kind]
      .compactMap { $0 }.joined(separator: " · ")
  }

  private func count(_ up: Int, of all: Int, _ words: LocalizedStringKey) -> some View {
    VStack(spacing: 2) {
      HStack(alignment: .firstTextBaseline, spacing: 4) {
        Text(String(up)).font(.title.weight(.semibold)).monospacedDigit()
        if up < all { Text("of \(all)").foregroundStyle(.secondary) }
      }
      Text(words).font(.callout).foregroundStyle(.secondary)
    }
    .frame(maxWidth: .infinity)
    .padding(.vertical, 4)
    .accessibilityElement(children: .combine)
  }

  private func page(of title: String, _ shown: Selection) -> some View {
    Button("Details of \(title)", systemImage: "chevron.right") { model.selection = shown }
      .labelStyle(.iconOnly).buttonStyle(.borderless)
      .help("Show the page of \(title)")
  }

  private func nothing(
    _ text: LocalizedStringKey, _ button: LocalizedStringKey, add: @escaping () -> Void
  ) -> some View {
    LabeledContent {
      Button(button, action: add)
    } label: {
      Text(text).foregroundStyle(.secondary)
    }
  }

  private func rows(of troubles: [Trouble]) -> some View {
    ForEach(troubles) { attention($0.title, $0.text, $0.shown ?? .home) }
  }

  private func attention(_ title: String, _ detail: String, _ shown: Selection) -> some View {
    LabeledContent {
      page(of: title, shown)
    } label: {
      Label(title, systemImage: "exclamationmark.triangle")
      Text(detail)
    }
  }

  private func show(_ tab: SettingsTab) {
    model.settingsTab = tab
    openSettings()
    NSApp.activate()
  }
}
