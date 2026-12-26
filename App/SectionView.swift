import Core
import SwiftUI

extension SidebarSection {
  var summary: String {
    switch self {
    case .sites: localized("The projects this Mac serves")
    case .services: localized("Web servers, databases and stores that run in the background")
    case .languages: localized("The language versions your sites and Terminal use")
    case .tools: localized("Pages that look into your databases, mail, caches and logs")
    }
  }

  func toggleLabel(hides: Bool) -> String {
    switch self {
    case .sites: hides ? localized("Hide the sites") : localized("Show the sites")
    case .services: hides ? localized("Hide the services") : localized("Show the services")
    case .languages: hides ? localized("Hide the languages") : localized("Show the languages")
    case .tools: hides ? localized("Hide the tools") : localized("Show the tools")
    }
  }

  var tile: Tile {
    switch self {
    case .sites: Tile(mark: "", symbol: "globe", tint: .teal)
    case .services: Tile(mark: "", symbol: "server.rack", tint: .green)
    case .languages: Tile(mark: "", symbol: "curlybraces", tint: .purple)
    case .tools: Tile(mark: "", symbol: "wrench.and.screwdriver", tint: .orange)
    }
  }
}

struct SectionRow: View {
  let model: AppModel
  let section: SidebarSection
  @Binding var isExpanded: Bool

  var body: some View {
    HStack {
      TileLabel(title: section.title, tile: section.tile)
      Spacer()
      Button {
        withAnimation { isExpanded.toggle() }
      } label: {
        Image(systemName: "chevron.right").imageScale(.small).fontWeight(.semibold)
          .rotationEffect(.degrees(isExpanded ? 90 : 0))
          .foregroundStyle(.secondary).frame(width: 14, height: 14).contentShape(.rect)
      }
      .buttonStyle(.plain)
      .accessibilityLabel(section.toggleLabel(hides: isExpanded))
      .help(section.toggleLabel(hides: isExpanded))
    }
    .contextMenu { SectionActions(model: model, section: section) }
  }
}

struct SectionActions: View {
  let model: AppModel
  let section: SidebarSection

  var body: some View {
    switch section {
    case .sites:
      Button("New Site…", systemImage: "plus") { model.isAddingSite = true }
        .disabled(model.webService == nil)
    case .services:
      Button("Add Service…", systemImage: "plus") { model.adding = .service }
      Button("Start All", systemImage: "play.fill") {
        Task { await model.startAll() }
      }
      .disabled(model.running.count == model.services.count)
      Button("Stop All", systemImage: "stop.fill") {
        Task { await model.stopAll() }
      }
      .disabled(model.running.isEmpty)
    case .languages:
      Button("Add Language…", systemImage: "plus") { model.adding = .language }
    case .tools:
      Button("Logs", systemImage: "text.alignleft") { model.selection = .logs }
      Button("Maintenance", systemImage: MaintenanceView.tile.symbol) {
        model.selection = .maintenance
      }
    }
  }
}

struct UpdateMark: View {
  let update: ProgramUpdate?

  var body: some View {
    if let update {
      Image(systemName: "arrow.down.circle").foregroundStyle(.tint)
        .accessibilityLabel(update.words).help(update.words)
    }
  }
}

struct SectionView: View {
  let model: AppModel
  let section: SidebarSection
  @Environment(\.openSettings) private var openSettings
  @State private var filter = ""

  private var status: String {
    switch section {
    case .sites:
      let unserved = model.sites.filter { $0.problem != nil }.count
      return unserved == 0
        ? localized(
          """
          \(model.sites.filter { model.status(of: $0).level == .running }.count) of \
          \(model.sites.count) running
          """)
        : localized("\(unserved) of \(model.sites.count) not served")
    case .services:
      return localized(
        "\(model.servers.filter(\.isRunning).count) of \(model.servers.count) running")
    case .languages: return localized("\(model.languageRows.count) installed")
    case .tools:
      return localized(
        "\(model.toolRows.filter(\.isInstalled).count) of \(model.toolRows.count) installed")
    }
  }

  var body: some View {
    Page(title: section.title, summary: section.summary, status: status, tile: section.tile) {
      let updates = model.updates
      switch section {
      case .sites:
        let sites = model.sites.filter {
          filter.isEmpty || $0.label.localizedCaseInsensitiveContains(filter)
            || $0.address.localizedCaseInsensitiveContains(filter)
        }
        Section {
          ForEach(sites, content: row)
          if model.sites.isEmpty {
            nothing("No site yet")
          } else if sites.isEmpty {
            nothing("No site matches")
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
      case .services:
        ForEach(ServiceKind.grouped(model.servers, by: \.kind), id: \.title) { group in
          Section(group.title) {
            ForEach(group.items) { row($0, updates) }
          }
        }
        if model.servers.isEmpty { Section { nothing("No service yet") } }
      case .languages:
        ForEach(ServiceKind.grouped(model.languageRows, by: \.kind), id: \.title) { group in
          Section(group.title) {
            ForEach(group.items) { language in
              let shown = Selection.language(language.id)
              row(
                language.fullTitle, language.kind.summary, tile: Tile(language.kind), show: shown,
                update: updates.first { $0.shown == shown && $0.kind == language.kind })
            }
          }
        }
        if model.languageRows.isEmpty { Section { nothing("No language yet") } }
      case .tools:
        Section(section.title) {
          row(
            localized("Logs"), localized("What the servers and sites wrote"),
            tile: Tile(mark: "", symbol: "text.alignleft"), show: .logs)
          row(
            localized("Maintenance"),
            localized("Build files, caches and what removed sites left behind"),
            tile: MaintenanceView.tile, show: .maintenance)
          ForEach(model.toolRows) { tool in
            row(
              tool.kind.name,
              tool.service?.status
                ?? (tool.isInstalled ? localized("Installed") : localized("Not installed")),
              tile: Tile(tool.kind), show: tool.selection,
              update: updates.first { $0.shown == tool.selection })
          }
        }
      }
    } trailing: {
      switch section {
      case .sites:
        Section {
          ForEach(model.sites.filter(\.isShared), id: \.address) { site in
            Toggle(
              isOn: Binding(
                get: { site.isShared },
                set: { on in
                  Task { await model.change(site.name) { $0.shared = on ? true : nil } }
                })
            ) {
              Text(site.label)
              Text(model.address(of: site)?.absoluteString ?? site.address)
            }
          }
          option(
            "Network and devices",
            "Which network shared sites answer on, and the certificate for other devices.",
            "Network…", .network)
        } header: {
          Text("Shared on the Local Network")
        } footer: {
          Text(
            model.sites.contains(where: \.isShared)
              ? "Other devices on the same network open a shared site at the same address."
              : "No site is shared. A site's page has the switch.")
        }
        Section("Options") {
          option(
            "New sites, projects folder, editor and browser",
            "What a new site starts with, where its folder is chosen and what opens a site.",
            "General…", .general)
        }
      case .services:
        Section {
          ForEach(model.servers, id: \.title) { service in
            StartsAtOpenToggle(title: service.title, service: service)
          }
        } header: {
          Text("Start When \(appName) Opens")
        } footer: {
          Text("The web server also starts by itself while there is a site.")
        }
        Section("Options") {
          if !model.backedUpServers.isEmpty { DailyBackupToggle() }
          option("Data and backups", "What the services keep on this Mac.", "Storage…", .storage)
        }
      case .languages:
        Section("Options") {
          option(
            "Terminal",
            model.usesTerminal
              ? "php, composer, node and the other commands work in Terminal."
              : "The commands are not switched on for Terminal.", "Terminal…", .terminal)
        }
      case .tools:
        Section("Options") {
          option("Check Setup", "What this Mac needs for the sites to work.", "Check…", .checkSetup)
        }
      }
    }
    .pageToolbar { SectionActions(model: model, section: section) }
  }

  private func row(_ site: Site) -> some View {
    let status = model.status(of: site)
    return LabeledContent {
      SiteMark(status: status)
      if status.level == .running {
        Button("Open in Browser") { Task { await model.open(site) } }
          .accessibilityLabel("Open \(site.label) in the browser")
      }
      SiteStartButton(model: model, site: site).labelStyle(.titleOnly)
      Button("Details") { model.selection = .site(site.name) }
        .accessibilityLabel("Details of \(site.label)")
    } label: {
      TileLabel(title: site.label, tile: model.tile(of: site))
      Text(
        site.problem
          ?? (status.level == .running
            ? model.address(of: site)?.absoluteString ?? site.address
            : "\(status.text), \(site.address)"))
    }
  }

  private func row(_ service: ServiceModel, _ updates: [ProgramUpdate]) -> some View {
    let sharer = model.sharer(ofPortOf: service)
    return LabeledContent {
      UpdateMark(update: updates.first { $0.shown == .service(service.id) })
      StateMark(service: service)
      if let sharer { FreePortButton(model: model, service: service, taken: sharer.port) }
      Button(service.isRunning ? "Stop" : "Start") {
        Task { await service.toggle() }
      }
      .disabled(service.isChanging)
      .accessibilityLabel(
        service.isRunning ? "Stop \(service.title)" : "Start \(service.title)")
      Button("Details") { model.selection = .service(service.id) }
        .accessibilityLabel("Details of \(service.title)")
    } label: {
      TileLabel(title: service.fullTitle, tile: Tile(service.kind))
      Text(words(of: service))
      if let sharer {
        Text("Port \(String(service.port)) is used by \(sharer.title)")
      }
    }
  }

  private func words(of service: ServiceModel) -> String {
    let second =
      service.kind == .apache ? model.httpsPort : service.kind.otherPort(for: service.port)
    let ports = (String(service.port), second.map(String.init))
    guard service.startFailure == nil else { return service.status }
    return switch (service.state, ports.1) {
    case (.running, let second?): localized("Running on ports \(ports.0) and \(second)")
    case (.stopped, let second?), (.exited, let second?):
      localized("\(service.status), ports \(ports.0) and \(second)")
    case (.stopped, nil), (.exited, nil): localized("\(service.status), port \(ports.0)")
    default: service.status
    }
  }

  private func row(
    _ title: String, _ detail: String, tile: Tile, show: Selection, update: ProgramUpdate? = nil
  ) -> some View {
    LabeledContent {
      UpdateMark(update: update)
      Button("Details") { model.selection = show }.accessibilityLabel("Details of \(title)")
    } label: {
      TileLabel(title: title, tile: tile)
      Text(detail)
    }
  }

  private func nothing(_ text: LocalizedStringKey) -> some View {
    Text(text).foregroundStyle(.secondary)
  }

  private func option(
    _ title: LocalizedStringKey, _ detail: LocalizedStringKey, _ button: LocalizedStringKey,
    _ tab: SettingsTab
  ) -> some View {
    LabeledContent {
      Button(button) {
        model.settingsTab = tab
        openSettings()
        NSApp.activate()
      }
    } label: {
      Text(title)
      Text(detail)
    }
  }
}
