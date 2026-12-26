import Core
import SwiftUI

struct MainView: View {
  @Bindable var model: AppModel
  @AppStorage("showsSites", store: AppModel.settings) private var showsSites = true
  @AppStorage("showsServices", store: AppModel.settings) private var showsServices = true
  @AppStorage("showsLanguages", store: AppModel.settings) private var showsLanguages = true
  @AppStorage("showsTools", store: AppModel.settings) private var showsTools = true
  @Environment(\.sidebarRowSize) private var rowSize
  @State private var columns = NavigationSplitViewVisibility.all

  var body: some View {
    NavigationSplitView(columnVisibility: $columns) {
      List(selection: $model.selection) {
        TileLabel(title: localized("Home"), tile: Tile(mark: "", symbol: "house", tint: .blue))
          .tag(Selection.home)
        if !model.sites.isEmpty {
          SectionRow(model: model, section: .sites, isExpanded: $showsSites)
            .tag(Selection.section(.sites))
          if showsSites {
            ForEach(model.sites) { site in
              HStack {
                TileLabel(title: site.label, tile: model.tile(of: site))
                Spacer()
                if site.isShared {
                  Image(systemName: "wifi").imageScale(.small).foregroundStyle(.secondary)
                    .accessibilityLabel("Shared on the local network")
                    .help("Shared on the local network")
                }
                SiteMark(status: model.status(of: site))
              }
              .padding(.leading, 18)
              .tag(Selection.site(site.name))
            }
          }
        }
        if !model.servers.isEmpty {
          SectionRow(model: model, section: .services, isExpanded: $showsServices)
            .tag(Selection.section(.services))
          if showsServices {
            ForEach(model.servers) { service in
              HStack {
                TileLabel(title: service.fullTitle, tile: Tile(service.kind))
                Spacer()
                StateMark(service: service)
              }
              .padding(.leading, 18)
              .tag(Selection.service(service.id))
            }
          }
        }
        if !model.languageRows.isEmpty {
          SectionRow(model: model, section: .languages, isExpanded: $showsLanguages)
            .tag(Selection.section(.languages))
          if showsLanguages {
            ForEach(model.languageRows) { row in
              TileLabel(title: row.fullTitle, tile: Tile(row.kind))
                .padding(.leading, 18)
                .tag(Selection.language(row.id))
            }
          }
        }
        SectionRow(model: model, section: .tools, isExpanded: $showsTools)
          .tag(Selection.section(.tools))
        if showsTools {
          TileLabel(title: localized("Logs"), tile: Tile(mark: "", symbol: "text.alignleft"))
            .padding(.leading, 18)
            .tag(Selection.logs)
          TileLabel(title: localized("Maintenance"), tile: MaintenanceView.tile)
            .padding(.leading, 18)
            .tag(Selection.maintenance)
          ForEach(model.toolRows) { row in
            HStack {
              TileLabel(title: row.kind.name, tile: Tile(row.kind))
              Spacer()
              if let service = row.service {
                StateMark(service: service)
              } else if !row.isInstalled {
                Text("Get").font(.caption).foregroundStyle(.secondary)
                  .accessibilityLabel("Not installed")
              }
            }
            .padding(.leading, 18)
            .tag(row.selection)
          }
        }
      }
      .environment(\.sidebarRowSize, rowSize == .small ? .medium : .large)
      .toolbar(removing: .sidebarToggle)
      .navigationSplitViewColumnWidth(min: 240, ideal: 300, max: 360)
      .toolbar {
        Menu("Add", systemImage: "plus") {
          Button("New Site…") { model.isAddingSite = true }
            .disabled(model.webService == nil)
          Button("Add Service…") { model.adding = .service }
          Button("Add Language…") { model.adding = .language }
        }
      }
      .sheet(item: $model.adding) { adding in
        AddServiceSheet(model: model, adding: adding)
      }
      .sheet(isPresented: $model.isAddingSite) {
        NewSiteSheet(model: model)
      }
    } detail: {
      if let site = model.selectedSite {
        SiteDetail(model: model, site: site).id(site.name)
      } else if let service = model.selectedService {
        ServiceDetail(model: model, service: service).id(service.id)
      } else if case .section(let section) = model.selection {
        SectionView(model: model, section: section).id(section)
      } else if model.selection == .logs {
        LogsView(model: model).pageToolbar()
      } else if model.selection == .maintenance {
        MaintenanceView(model: model)
      } else if case .language(let id) = model.selection,
        let row = model.languageRows.first(where: { $0.id == id })
      {
        if row.kind == .php {
          PHPView(model: model, line: row.line).id(id)
        } else if row.kind == .node {
          NodeView(model: model, version: row.version).id(id)
        } else {
          RuntimeView(model: model, kind: row.kind, version: row.version).id(id)
        }
      } else if case .tool(let id) = model.selection,
        let kind = model.toolRows.first(where: { $0.id == id })?.kind
      {
        ToolView(model: model, kind: kind).id(id)
      } else if !model.isEmpty {
        HomeView(model: model)
      } else {
        WelcomeView(model: model)
      }
    }
    .onChange(of: columns) { columns = .all }
  }
}

struct LogButton: View {
  let model: AppModel
  let file: URL

  var body: some View {
    Button(file.lastPathComponent) { model.show(log: file) }
      .help("Show \(file.lastPathComponent) in Logs")
  }
}

func copyText(_ text: String) {
  NSPasteboard.general.clearContents()
  NSPasteboard.general.setString(text, forType: .string)
}

struct CopyButton: View {
  let text: String

  var body: some View {
    Button("Copy \(text)", systemImage: "doc.on.doc") { copyText(text) }
      .labelStyle(.iconOnly).buttonStyle(.borderless).help("Copy \(text)")
  }
}

struct StateMark: View {
  let service: ServiceModel

  var body: some View {
    Image(systemName: service.stateSymbol)
      .imageScale(.small)
      .foregroundStyle(
        service.needsAttention ? Color.orange : service.isRunning ? Color.green : Color.secondary
      )
      .accessibilityLabel(service.status)
      .help(service.status)
  }
}

struct PortField: View {
  let label: String
  let port: Int
  let lowest: Int
  let change: (Int) async -> Void
  @State private var entry = 0

  var body: some View {
    TextField(label, value: $entry, format: .number.grouping(.never))
      .labelsHidden()
      .monospaced()
      .multilineTextAlignment(.trailing)
      .frame(width: 64)
      .onAppear { entry = port }
      .onChange(of: port) { entry = port }
      .onSubmit {
        if (lowest...65535).contains(entry) {
          Task { await change(entry) }
        } else {
          entry = port
        }
      }
      .help(
        "A number from \(String(lowest)) to 65535. Press Return to use it; a running service restarts."
      )
  }
}

struct UpdateButton: View {
  let model: AppModel
  let kind: ServiceKind
  let version: String

  var body: some View {
    if let entry = model.update(for: kind, version: version) {
      if model.installing.contains(entry.id) {
        InstallProgress(model: model, ids: [entry.id])
      } else {
        Button(entry.version == version ? "Install Newer Build" : "Update to \(entry.version)") {
          Task { await model.update(kind, from: version, to: entry) }
        }
        .help(
          entry.version == version
            ? "Installs a newer build of \(version) and keeps the data. A running service restarts."
            : "Installs \(entry.version) and keeps the data. A running service restarts.")
      }
    }
  }
}

struct UpdateSection: View {
  let model: AppModel
  let kind: ServiceKind
  let version: String

  var body: some View {
    if let entry = model.update(for: kind, version: version) {
      Section {
        LabeledContent {
          UpdateButton(model: model, kind: kind, version: version)
        } label: {
          Label(
            ProgramUpdate(kind: kind, installed: version, version: entry.version, shown: .home)
              .words, systemImage: "arrow.down.circle")
          Text(
            entry.version == version
              ? "The same version, built again. Its data stays."
              : "Installed now: \(version). Its data stays.")
        }
      }
    }
  }
}

struct FreePortButton: View {
  let model: AppModel
  let service: ServiceModel
  let taken: Int

  var body: some View {
    let free = model.freePort(for: service, insteadOf: taken)
    Button("Use Port \(String(free))") {
      Task { await model.useFreePort(free, insteadOf: taken, for: service) }
    }
    .accessibilityLabel("Use port \(String(free)) for \(service.title)")
  }
}

struct ServiceDetail: View {
  @Bindable var model: AppModel
  let service: ServiceModel
  @State private var caught: String?
  @State private var storage: ServiceStorage?
  @State private var dataCopies: [(version: String, folder: URL)] = []

  var body: some View {
    Page(
      title: service.title, summary: service.kind.summary, status: service.pageStatus,
      service: service, tile: Tile(service.kind)
    ) {
      UpdateSection(model: model, kind: service.kind, version: service.version)
      let sharer = model.sharer(ofPortOf: service)
      if let taken = service.takenPort ?? sharer?.port {
        let own = model.holder(ofPort: taken, wantedBy: service) ?? sharer
        Section {
          LabeledContent {
            FreePortButton(model: model, service: service, taken: taken)
          } label: {
            Label(
              own.map { localized("Port \(String(taken)) is used by \($0.title)") }
                ?? localized("Port \(String(taken)) is used by another app"),
              systemImage: "exclamationmark.triangle")
            Text(
              (taken == service.port || service.kind == .apache
                ? ""
                : localized("\(service.title) needs it beside port \(String(service.port)).") + " ")
                + (own == nil
                  ? localized("\(appName) did not start that app and will not stop it.")
                  : localized("With a port of its own, \(service.title) runs beside it.")))
          }
        }
      }
      if service.kind == .mailpit {
        Section {
          LabeledContent {
            Button("Open Mail in Browser") {
              Task {
                if let page = await model.page(of: service) { OpenIn.browse(page) }
              }
            }
          } label: {
            Text(caught ?? localized("Caught mail"))
            Text("Every message your sites send stops here. Nothing leaves this Mac.")
          }
          .task(id: service.isRunning) {
            while !Task.isCancelled {
              caught = await model.caughtMail(of: service)
              try? await Task.sleep(for: .seconds(5))
            }
          }
          Toggle(isOn: $model.catchesMail) {
            Text("Catch mail sent by sites")
            Text("Switched off, PHP's mail() hands mail to this Mac's own mail program.")
          }
        } footer: {
          Text(
            """
            PHP's mail() arrives here by itself. A site that sends by SMTP uses host 127.0.0.1 \
            and port \(String(service.port)), with no user name, password or encryption.
            """)
        }
      }
      if service.kind == .pgweb {
        Section {
          LabeledContent {
            Button("Open pgweb") {
              Task {
                if let page = await model.page(of: service) { OpenIn.browse(page) }
              }
            }
          } label: {
            Text("PostgreSQL in the browser")
            Text(
              """
              A PostgreSQL server's page opens its databases here, already connected. \
              Open pgweb by itself to connect to a server somewhere else.
              """)
          }
        }
      }
      Section("Connection") {
        LabeledContent("Host and port") {
          HStack(spacing: 2) {
            address("127.0.0.1:")
            PortField(
              label: localized("Port"), port: service.port, lowest: service.kind.lowestPort
            ) {
              await model.setPort($0, of: service)
            }
            CopyButton(text: "127.0.0.1:\(service.port)").padding(.leading, 6)
          }
        }
        if service.kind == .apache {
          LabeledContent("HTTPS port") {
            PortField(label: localized("HTTPS port"), port: model.httpsPort, lowest: 1) {
              await model.setPort($0, key: "httpsPort", of: service)
            }
          }
        }
        if let user = service.kind.user {
          LabeledContent("User") {
            Text("\(user), no password")
            CopyButton(text: user)
          }
        }
        ForEach(service.kind.keys) { key in
          LabeledContent(key.title) { copied(key.value) }
        }
        if service.kind == .typesense {
          LabeledContent(
            "Second port",
            value: localized("\(String(service.port - 1)), used by Typesense itself"))
        }
        if service.kind == .mongodb || service.kind == .meilisearch {
          LabeledContent("Sign-in", value: localized("None"))
        }
        LabeledContent(
          "Reachable from",
          value: service.kind == .apache
            ? localized("This Mac only, until a site is shared")
            : service.kind == .nginx
              ? localized("Apache on this Mac only") : localized("This Mac only"))
        if let url = service.connectionURL {
          LabeledContent("Connection URL") { copied(url) }
        }
      }
      if !service.kind.options.isEmpty {
        Section {
          ForEach(service.kind.options) { option in
            Picker(
              selection: Binding(
                get: { model.choice(of: option, for: service) },
                set: { index in Task { await model.setChoice(index, of: option, for: service) } })
            ) {
              ForEach(option.choices.indices, id: \.self) { Text(option.choices[$0].title).tag($0) }
            } label: {
              Text(option.title)
              Text(option.detail)
              if let own = service.kind.ownValue(
                of: option, for: service.program, in: model.locations)
              {
                Text("Your own settings say \(own), and they win.")
              }
            }
          }
          if service.kind.extraSettings(of: service.program, in: model.locations) != nil {
            LabeledContent {
              Button("Edit my.cnf…") {
                guard let file = model.extraSettings(of: service) else { return }
                OpenIn.open(
                  file, with: OpenIn.editor ?? URL(filePath: "/System/Applications/TextEdit.app"))
              }
            } label: {
              Text("Your own settings")
              Text(
                """
                Lines in my-extra.cnf, such as the memory or the time zone. The server reads \
                them when you come back to \(appName).
                """)
            }
          }
        } header: {
          Text("Settings")
        } footer: {
          Text("A running service restarts when a setting changes.")
        }
      }
    } trailing: {
      if service.database != nil {
        let tool = model.databaseTool(for: service)
        DatabasesSection(
          service: service, tool: tool ?? "",
          open: tool.map { _ in
            { name in
              guard let link = await model.databaseLink(for: service, database: name) else {
                return false
              }
              return OpenIn.browse(link)
            }
          })
      }
      Section {
        LabeledContent("Version", value: service.version)
        LabeledContent("Log") { LogButton(model: model, file: service.log) }
        StartsAtOpenToggle(title: localized("Start when \(appName) opens"), service: service)
      } header: {
        Text("Version and Startup")
      } footer: {
        if let origin = service.kind.origin { Text(origin) }
      }
      if let storage {
        Section("Storage") {
          kept(localized("Data and settings"), storage.dataBytes, in: storage.data)
          if service.database != nil {
            kept(
              localized("Backups"), storage.backupBytes, in: storage.backups,
              detail: storage.lastBackup.map {
                localized("Last backup: \($0.formatted(date: .abbreviated, time: .shortened))")
              } ?? localized("No backup yet. Backups… on a database makes one."))
          }
          ForEach(dataCopies, id: \.version) { copy in
            LabeledContent {
              Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([copy.folder])
              }
              Button("Move Copy to Trash") {
                try? FileManager.default.trashItem(at: copy.folder, resultingItemURL: nil)
                dataCopies.removeAll { $0.version == copy.version }
              }
            } label: {
              Text("Data of version \(copy.version)")
              Text(
                """
                Copied before \(service.kind.name) upgraded its data for a newer version. \
                Not needed once the newer version works.
                """)
            }
          }
        }
      }
      RemoveVersionSection(model: model, kind: service.kind, version: service.version)
    }
    .pageToolbar {
      Button(
        service.isRunning ? "Stop" : "Start",
        systemImage: service.isRunning ? "stop.fill" : "play.fill"
      ) {
        Task { await service.toggle() }
      }
      .disabled(service.isChanging)
    }
    .task(
      id: "\(service.id) \(service.isRunning) \(service.backups.values.map(\.count).reduce(0, +))"
    ) {
      let found = await model.storage(of: service)
      storage = found
      dataCopies =
        service.kind == .meilisearch
        ? Meilisearch.copies(in: found.data.appending(path: "data")) : []
    }
  }

  private func kept(_ title: String, _ bytes: Int, in folder: URL, detail: String? = nil)
    -> some View
  {
    LabeledContent {
      Text(bytes == 0 ? localized("Nothing yet") : bytes.formatted(.byteCount(style: .file)))
      Button("Show in Finder") { NSWorkspace.shared.open(folder) }
        .disabled(!FileManager.default.fileExists(atPath: folder.path))
        .accessibilityLabel("Show \(title.lowercased()) in Finder")
    } label: {
      Text(title)
      if let detail { Text(detail) }
    }
  }

  private func copied(_ text: String) -> some View {
    HStack {
      address(text)
      CopyButton(text: text)
    }
  }

  func address(_ text: String) -> some View {
    Text(text).monospaced().textSelection(.enabled)
  }
}
