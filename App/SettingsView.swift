import Core
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

struct StartsAtOpenToggle: View {
  let title: String
  @AppStorage private var isOn: Bool

  init(title: String, service: ServiceModel) {
    self.title = title
    _isOn = AppStorage(wrappedValue: false, service.startsAtOpenKey, store: AppModel.settings)
  }

  var body: some View {
    Toggle(title, isOn: $isOn)
  }
}

struct SettingsView: View {
  @Bindable var model: AppModel

  var body: some View {
    TabView(selection: $model.settingsTab) {
      Tab("General", systemImage: "gearshape", value: SettingsTab.general) {
        GeneralSettings(model: model)
      }
      Tab("Network", systemImage: "network", value: SettingsTab.network) {
        NetworkSettings(model: model)
      }
      Tab("Terminal & Agents", systemImage: "terminal", value: SettingsTab.terminal) {
        TerminalSettings(model: model)
      }
      Tab("Storage", systemImage: "internaldrive", value: SettingsTab.storage) {
        StorageSettings(model: model)
      }
      Tab("Check Setup", systemImage: "checkmark.seal", value: SettingsTab.checkSetup) {
        CheckSetupView(model: model)
      }
      Tab("About", systemImage: "info.circle", value: SettingsTab.about) {
        AboutSettings()
      }
    }
    .frame(width: 620, height: 500)
  }
}

struct AppChoice: View {
  let title: LocalizedStringKey
  let known: [String]
  var automatic: String?
  @AppStorage private var path: String
  @State private var isChoosing = false

  init(_ title: LocalizedStringKey, key: String, known: [String], automatic: String? = nil) {
    self.title = title
    self.known = known
    self.automatic = automatic
    _path = AppStorage(wrappedValue: "", key, store: AppModel.settings)
  }

  var body: some View {
    let apps = OpenIn.installed(known)
    Picker(
      title,
      selection: Binding(
        get: { path },
        set: { chosen in
          if chosen == "other" { isChoosing = true } else { path = chosen }
        })
    ) {
      Text(
        automatic ?? apps.first.map { localized("Automatic (\(OpenIn.name(of: $0)))") }
          ?? localized("None found")
      )
      .tag("")
      ForEach(apps, id: \.path) { Text(OpenIn.name(of: $0)).tag($0.path) }
      if !path.isEmpty, !apps.contains(where: { $0.path == path }) {
        Text(OpenIn.name(of: URL(filePath: path))).tag(path)
      }
      Divider()
      Text("Other…").tag("other")
    }
    .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.application]) { result in
      if case .success(let app) = result { path = app.path }
    }
  }
}

struct GeneralSettings: View {
  let model: AppModel
  @AppStorage("projectsFolder", store: AppModel.settings) private var projectsFolder = ""
  @AppStorage("addsProjectFolders", store: AppModel.settings) private var addsProjectFolders =
    false
  @AppStorage("newSiteServer", store: AppModel.settings) private var newSiteServer = ""
  @AppStorage("newSiteDatabase", store: AppModel.settings) private var newSiteDatabase = ""
  @State private var opensAtLogin = SMAppService.mainApp.status == .enabled
  @State private var loginFailure: String?
  @AppStorage("asksBeforeQuitting", store: AppModel.settings) private var asksBeforeQuitting = true
  @AppStorage("showsInMenuBar", store: AppModel.settings) private var showsInMenuBar = true
  @AppStorage("showsInDock", store: AppModel.settings) private var showsInDock = true
  @AppStorage("updatesByThemselves", store: AppModel.settings) private var updatesByThemselves =
    false
  @State private var isChoosingFolder = false
  @AppStorage("language", store: AppModel.settings) private var language = ""

  var body: some View {
    Form {
      Section {
        LanguagePicker()
        if language != AppModel.languageAtOpen {
          LabeledContent("A change applies when \(appName) is opened again.") {
            Button("Reopen Now") { model.reopen() }
          }
        }
      }
      Section {
        Toggle("Open \(appName) at login", isOn: $opensAtLogin)
          .onChange(of: opensAtLogin) { setOpensAtLogin() }
        Toggle(isOn: $asksBeforeQuitting) {
          Text("Ask before quitting")
          Text("Quitting stops every site and service.")
        }
      } header: {
        Text("Startup")
      } footer: {
        if let loginFailure {
          VStack(alignment: .leading) {
            Label(loginFailure, systemImage: "exclamationmark.triangle")
            Button("Open Login Items Settings") { SMAppService.openSystemSettingsLoginItems() }
          }
        }
      }
      Section {
        Toggle("Show in menu bar", isOn: $showsInMenuBar).disabled(!showsInDock)
        Toggle("Show in Dock", isOn: $showsInDock).disabled(!showsInMenuBar)
          .onChange(of: showsInDock) {
            NSApp.setActivationPolicy(showsInDock ? .regular : .accessory)
            NSApp.activate()
          }
      } header: {
        Text("Appearance")
      } footer: {
        Text("One of the two stays on, so \(appName) can always be reached.")
      }
      Section {
        LabeledContent {
          Text(model.noticePermission?.words ?? "")
          if model.noticePermission == .notAsked {
            Button("Allow…") {
              Task { await model.allowNotices() }
            }
          }
        } label: {
          Text("Tell me when something stops")
          Text(
            """
            A server, a site's command or a public link that stopped by itself, and a daily \
            backup that failed.
            """)
        }
      } header: {
        Text("Notifications")
      } footer: {
        if model.noticePermission == .off {
          Text("Switched off for \(appName) in System Settings, Notifications.")
        }
      }
      Section {
        Toggle(isOn: $updatesByThemselves) {
          Text("Install updates of languages and services by themselves")
          Text(
            """
            Only inside a version line, such as 8.4.1 to 8.4.2; a database never moves to a \
            new major version by itself. A running service restarts.
            """)
        }
      } header: {
        Text("Updates")
      }
      Section("Projects") {
        LabeledContent {
          Text(projectsFolder.isEmpty ? localized("Not chosen") : projectsFolder)
            .lineLimit(1).truncationMode(.head)
          Button("Choose…") { isChoosingFolder = true }
        } label: {
          Text("Projects folder")
          Text("Choosing a new site's folder starts here.")
        }
        Toggle(
          isOn: Binding(
            get: { addsProjectFolders },
            set: {
              model.setAddsProjectFolders($0)
              addsProjectFolders = $0
            })
        ) {
          Text("Add new folders as sites")
          Text(
            """
            A project that appears in the projects folder from now on is served at its \
            folder's name. Folders already there are left alone.
            """)
        }
        .disabled(projectsFolder.isEmpty)
        AppChoice("Editor", key: "editorApp", known: OpenIn.editors)
        AppChoice("Terminal", key: "terminalApp", known: OpenIn.terminals)
        AppChoice(
          "Browser", key: "browserApp", known: OpenIn.browsers,
          automatic: localized("Default browser"))
      }
      Section {
        Picker("Web server for new sites", selection: $newSiteServer) {
          Text("Apache").tag("")
          if model.hasNginx || newSiteServer == "nginx" { Text("nginx").tag("nginx") }
        }
        Picker("Database for new sites", selection: $newSiteDatabase) {
          Text("None").tag("")
          ForEach(model.databaseServers) { Text("A new one on \($0.title)").tag($0.id) }
          if !newSiteDatabase.isEmpty,
            !model.databaseServers.contains(where: { $0.id == newSiteDatabase })
          {
            Text("\(newSiteDatabase), not installed").tag(newSiteDatabase)
          }
        }
      } header: {
        Text("New Sites")
      } footer: {
        Text(
          model.hasNginx
            ? "The New Site sheet starts with these; each site can differ."
            : "nginx is not installed. Add it with Add Service to choose it here.")
      }
      if !model.backedUpServers.isEmpty {
        Section("Databases") { DailyBackupToggle() }
      }
    }
    .formStyle(.grouped)
    .task { if !runsTests { await model.refreshNoticePermission() } }
    .fileImporter(isPresented: $isChoosingFolder, allowedContentTypes: [.folder]) { result in
      if case .success(let chosen) = result { projectsFolder = chosen.path }
    }
  }

  private func setOpensAtLogin() {
    let service = SMAppService.mainApp
    guard opensAtLogin != (service.status == .enabled) else { return }
    do {
      try opensAtLogin ? service.register() : service.unregister()
      loginFailure = nil
    } catch {
      loginFailure = localized(
        """
        macOS did not allow it. In System Settings, General, Login Items & Extensions, \
        allow \(appName), or add it to Open at Login.
        """)
    }
    opensAtLogin = service.status == .enabled
  }
}

struct NetworkSettings: View {
  @Bindable var model: AppModel
  @State private var networks: [(interface: String, address: [UInt8])] = []
  @State private var deviceCertificate: URL?

  var body: some View {
    Form {
      Section("Local Addresses") {
        LabeledContent {
          Text(".local").monospaced()
        } label: {
          Text("Every site ends in")
          Text("You type only the first part of an address. More names are set on a site's page.")
        }
        LabeledContent {
          Text(
            model.namesWithoutAnswer.isEmpty
              ? "Working" : "\(model.namesWithoutAnswer.count) names not announced")
          Button("Check Setup…") { model.settingsTab = .checkSetup }
        } label: {
          Text("Address lookup")
          Text("Announced with Bonjour, which is part of macOS.")
        }
      }
      Section {
        LabeledContent {
          Text(model.certificateIsTrusted ? "Trusted on this Mac" : "Not trusted yet")
          if !model.certificateIsTrusted, model.authorityCertificate != nil {
            Button("Trust…") { Task { await model.trustCertificate() } }
          }
        } label: {
          Text("On this Mac")
          Text("Made on this Mac and kept in your login keychain. Its private key never leaves.")
        }
        if let deviceCertificate {
          LabeledContent {
            VStack(alignment: .trailing) {
              ShareLink("Send Certificate…", item: deviceCertificate)
              if let address = model.certificateAddress { QRCode(text: address) }
            }
          } label: {
            Text("On other devices")
            Text(model.deviceTrustSteps)
          }
        }
      } header: {
        Text("HTTPS Certificate")
      }
      Section {
        Picker("Share on", selection: $model.sharingInterface) {
          Text(
            networks.first.map { localized("Automatic (\(name($0)))") } ?? localized("Automatic")
          )
          .tag("")
          ForEach(networks, id: \.interface) { Text(name($0)).tag($0.interface) }
          if !model.sharingInterface.isEmpty,
            !networks.contains(where: { $0.interface == model.sharingInterface })
          {
            Text("\(model.sharingInterface), not connected").tag(model.sharingInterface)
          }
        }
        LabeledContent(
          "Shared now",
          value: model.sites.contains(where: \.isShared)
            ? model.sites.filter(\.isShared).map(\.address).formatted() : localized("No site"))
      } header: {
        Text("Local Network")
      } footer: {
        Text(
          """
          Each site has its own switch, Share on the local network. A shared site opens on \
          other devices on the chosen network, at the same address.
          """)
      }
    }
    .formStyle(.grouped)
    .task {
      networks = LocalNetwork.addresses()
      deviceCertificate = await model.certificateForDevices()
    }
  }

  private func name(_ network: (interface: String, address: [UInt8])) -> String {
    "\(network.interface), \(network.address.map(String.init).joined(separator: "."))"
  }
}

struct DailyBackupToggle: View {
  @AppStorage("backsUpDaily", store: AppModel.settings) private var backsUpDaily = false

  var body: some View {
    Toggle(isOn: $backsUpDaily) {
      Text("Back up every database once a day")
      Text(
        """
        While \(appName) is open, for the servers that run. The newest 7 daily backups \
        of each database are kept; Backups… on a server's page lists them.
        """)
    }
  }
}

struct StorageSettings: View {
  let model: AppModel
  @State private var isConfirming = false
  @State private var isChoosingExport = false
  @State private var isRemoving = false

  var body: some View {
    Form {
      Section {
        ForEach(model.storage) { row in
          LabeledContent(
            row.title,
            value: row.bytes == 0
              ? localized("Nothing yet") : row.bytes.formatted(.byteCount(style: .file)))
        }
        if model.storage.isEmpty {
          ProgressView().controlSize(.small)
        } else {
          LabeledContent(
            "Total",
            value: model.storage.map(\.bytes).reduce(0, +).formatted(.byteCount(style: .file)))
        }
      } header: {
        Text("Used by \(appName)")
      } footer: {
        Text("Time Machine leaves the programs out: they can be installed again.")
      }
      Section("Where \(appName) Keeps Things") {
        folder("Everything it installs, your databases and backups", model.dataFolder)
        folder("Logs", model.logFolder)
      }
      Section("Outside Those Folders") {
        LabeledContent(
          "HTTPS certificate",
          value: model.certificateIsTrusted
            ? localized("Trusted, in your login keychain") : localized("Not trusted"))
        LabeledContent(
          "Terminal lines",
          value: model.usesTerminal ? localized("Two lines in ~/.zshrc") : localized("Not there"))
        LabeledContent(
          "Open at login",
          value: SMAppService.mainApp.status == .enabled ? localized("On") : localized("Off"))
      }
      Section {
        LabeledContent {
          if isRemoving {
            ProgressView().controlSize(.small)
          } else {
            Button("Remove Everything…", role: .destructive) { isConfirming = true }
          }
        } label: {
          Text("Remove everything \(appName) installed")
          Text(
            """
            All of the above goes after you confirm, and \(appName) quits. \
            Your project folders are never touched.
            """)
        }
      } footer: {
        if let failure = model.removalFailure {
          Label(failure, systemImage: "exclamationmark.triangle")
        }
      }
    }
    .formStyle(.grouped)
    .task { await model.measureStorage() }
    .confirmationDialog("Remove everything \(appName) installed?", isPresented: $isConfirming) {
      if !model.backedUpServers.isEmpty {
        Button("Export Databases, Then Remove…") { isChoosingExport = true }
      }
      Button(
        model.backedUpServers.isEmpty ? "Remove Everything" : "Remove Without Exporting",
        role: .destructive
      ) { remove(exportingTo: nil) }
    } message: {
      Text(
        """
        Every program, database, backup, log and setting is removed, the certificate is no \
        longer trusted, and \(appName) quits. This cannot be undone. \
        Your project folders are not touched.
        """)
    }
    .fileImporter(isPresented: $isChoosingExport, allowedContentTypes: [.folder]) { result in
      if case .success(let folder) = result { remove(exportingTo: folder) }
    }
  }

  private func folder(_ title: LocalizedStringKey, _ folder: URL) -> some View {
    LabeledContent {
      Button("Show in Finder") { NSWorkspace.shared.open(folder) }
    } label: {
      Text(title)
      Text(folder.path.replacing(NSHomeDirectory(), with: "~"))
    }
  }

  private func remove(exportingTo folder: URL?) {
    isRemoving = true
    Task {
      defer { isRemoving = false }
      guard await model.removeEverything(exportingTo: folder) else { return }
      if SMAppService.mainApp.status == .enabled { try? await SMAppService.mainApp.unregister() }
      NSApp.terminate(nil)
    }
  }
}

struct TerminalSettings: View {
  let model: AppModel
  @AppStorage("agentsAllowed", store: AppModel.settings) private var agentsAllowed = false
  @AppStorage("agentsMayRun", store: AppModel.settings) private var agentsMayRun = true
  @AppStorage("agentsMayCreate", store: AppModel.settings) private var agentsMayCreate = true
  @AppStorage("agentsMayChange", store: AppModel.settings) private var agentsMayChange = true
  @AppStorage("agentsMayInstall", store: AppModel.settings) private var agentsMayInstall = false
  @State private var isConnecting = false

  var body: some View {
    Form {
      Section {
        Toggle(
          isOn: Binding(get: { model.usesTerminal }, set: { model.setUsesTerminal($0) })
        ) {
          Text("Use \(appName)'s tools in Terminal")
          Text(
            """
            Adds two lines to ~/.zshrc, or takes them out again. \
            Open a new Terminal window afterwards.
            """)
        }
        ForEach(model.otherShells) { shell in
          Toggle(
            isOn: Binding(get: { model.uses(shell) }, set: { model.setUses($0, shell) })
          ) {
            Text(
              shell.id == "zshenv"
                ? localized("Also for editors and scripts") : localized("Also in \(shell.id)"))
            Text(shell.file.path.replacing(NSHomeDirectory(), with: "~"))
          }
        }
      } footer: {
        if let failure = model.terminalFailure {
          Label(failure, systemImage: "exclamationmark.triangle")
        }
      }
      Section("Commands") {
        Text(model.commands.isEmpty ? localized("None yet") : model.commands.formatted())
          .foregroundStyle(.secondary)
          .textSelection(.enabled)
        LabeledContent {
          Text("\(appName.lowercased()) help").monospaced().textSelection(.enabled)
        } label: {
          Text("\(appName)'s own command")
          Text("status, start, stop, site add, db create, logs and more, while \(appName) is open.")
        }
        LabeledContent("Folder") {
          Text(model.launcherFolder.path).lineLimit(1).truncationMode(.head)
          Button("Show in Finder") { NSWorkspace.shared.open(model.launcherFolder) }
        }
      }
      Section {
        Toggle(isOn: $agentsAllowed) {
          Text("Let AI agents use \(appName)")
          Text("An agent you connect sees the sites, the services and their logs.")
        }
        if agentsAllowed {
          Toggle("Agents may start and stop services", isOn: $agentsMayRun)
          Toggle("Agents may create sites and databases", isOn: $agentsMayCreate)
          Toggle(isOn: $agentsMayChange) {
            Text("Agents may change settings")
            Text(
              """
              A site's values, commands and PHP version, PHP's extensions, a service's \
              settings. You see a question before a command is added or switched on, a \
              php.ini line is added, a project's .env file is written or a project is set up.
              """)
          }
          Picker(selection: $agentsMayInstall) {
            Text("Never").tag(false)
            Text("Ask me each time").tag(true)
          } label: {
            Text("Agents may install programs")
            Text("From \(appName)'s list only; you see a question in \(appName) each time.")
          }
          LabeledContent(
            "Remove a site, a program or a database",
            value: localized("Never: only you, in the window"))
          LabeledContent {
            Button("Connect an Agent…") { isConnecting = true }
          } label: {
            Text("Model Context Protocol")
            Text("The agent starts \(appName.lowercased()) mcp by itself once it is set up.")
          }
        }
      } header: {
        Text("AI Agents")
      }
    }
    .formStyle(.grouped)
    .sheet(isPresented: $isConnecting) {
      ConnectAgentSheet(model: model, command: model.ownCommand.path)
    }
  }
}

struct ConnectAgentSheet: View {
  let model: AppModel
  let command: String
  @Environment(\.dismiss) private var dismiss
  @State private var connected: [String: Bool] = [:]
  @State private var failure: String?

  private var name: String { appName.lowercased() }
  private var agents: [AgentConnection] { model.agentConnections }
  private var forClaude: String {
    "claude mcp add --scope user \(name) -- \"\(command)\" mcp"
  }
  private var forCodex: String { "codex mcp add \(name) -- \"\(command)\" mcp" }
  private var forOthers: String {
    """
    {"mcpServers": {"\(name)": {"command": "\(command)", "args": ["mcp"]}}}
    """
  }

  var body: some View {
    Form {
      if !agents.isEmpty {
        Section {
          ForEach(agents) { agent in
            LabeledContent {
              if let isOn = connected[agent.id] {
                Button(isOn ? "Disconnect" : "Connect") {
                  Task {
                    failure = await model.setConnected(!isOn, agent)
                    connected[agent.id] = await model.isConnected(agent)
                  }
                }
                .accessibilityLabel(isOn ? "Disconnect \(agent.title)" : "Connect \(agent.title)")
              } else {
                ProgressView().controlSize(.small)
              }
            } label: {
              Text(agent.title)
              Text(connected[agent.id] == true ? "Connected" : "Found on this Mac")
            }
          }
          if let failure { Label(failure, systemImage: "exclamationmark.triangle") }
        } header: {
          Text("Connect an Agent")
        } footer: {
          Text(
            """
            Connect writes one entry named \(name) into the agent's own list of MCP servers \
            and, for Claude Code, a link to the skill below into its folder of skills; \
            Disconnect takes both out. Start the agent again afterwards.
            """)
        }
      }
      Section {
        LabeledContent {
          Button("Show in Finder") {
            NSWorkspace.shared.activateFileViewerSelecting([model.skillFolder])
          }
        } label: {
          Text("What an agent should know about \(appName) \(appVersion)")
          Text(
            """
            One folder for each language of \(appName), written again each time it opens. \
            Copy one for an agent that is not connected here.
            """)
        }
      } header: {
        Text("Skill for Agents")
      }
      Section {
        setup("Claude Code", localized("Run this once in Terminal."), forClaude)
        setup("Codex", localized("Run this once in Terminal."), forCodex)
        setup(
          localized("Cursor and other agents"),
          localized("Add this to the agent's list of MCP servers."), forOthers)
      } header: {
        Text(agents.isEmpty ? "Connect an Agent" : "By Hand")
      }
    }
    .formStyle(.grouped)
    .frame(width: 520, height: agents.isEmpty ? 430 : 660)
    .task {
      for agent in model.agentConnections {
        connected[agent.id] = await model.isConnected(agent)
      }
    }
    .toolbar {
      ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
    }
  }

  private func setup(_ title: String, _ detail: String, _ text: String) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      LabeledContent {
        Button("Copy") {
          copyText(text)
        }
      } label: {
        Text(title)
        Text(detail)
      }
      Text(text).font(.callout).monospaced().textSelection(.enabled)
    }
  }
}

struct LanguagePicker: View {
  @AppStorage("language", store: AppModel.settings) private var language = ""

  var body: some View {
    Picker("Language", selection: $language) {
      Text("System Language").tag("")
      Divider()
      ForEach(AppModel.languages, id: \.code) { Text(verbatim: $0.name).tag($0.code) }
    }
  }
}
