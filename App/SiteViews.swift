import Core
import SwiftUI

struct SiteDetail: View {
  @Bindable var model: AppModel
  let site: Site
  @Environment(\.openURL) private var openURL
  @State private var isChoosingFolder = false
  @State private var isDuplicating = false
  @State private var isRenaming = false
  @State private var newName = ""
  @State private var isEditingRules = false
  @State private var isAddingCommand = false
  @State private var isAddingValue = false
  @State private var isWritingEnv = false
  @State private var isWritingWordPress = false
  @State private var noteChanges = 0
  @State private var showsValues = false
  @State private var isSettingUp = false
  @State private var entryName = ""
  @State private var entryText = ""

  private var values: [String: String] { site.environment ?? [:] }

  private func add(_ command: SiteCommand) {
    Task { await model.change(site.name) { $0.commands = ($0.commands ?? []) + [command] } }
  }

  private func change(_ command: SiteCommand, _ edit: @escaping (inout [SiteCommand]) -> Void) {
    Task {
      await model.change(site.name) {
        var commands = $0.commands ?? []
        edit(&commands)
        $0.commands = commands.isEmpty ? nil : commands
      }
    }
  }

  private func setValue(_ value: String?, for name: String) {
    Task {
      await model.change(site.name) {
        var values = $0.environment ?? [:]
        values[name] = value
        $0.environment = values.isEmpty ? nil : values
      }
    }
  }

  @ViewBuilder private var needsSection: some View {
    let needs = model.needs(of: site)
    let database = model.databaseInEnv(of: site)
    let unmade = database.flatMap { $0.link == nil && $0.server?.isRunning == true ? $0 : nil }
    let troubles = model.troubles.filter {
      $0.shown == .site(site.name) && $0.id != "site \(site.name)"
    }
    if site.problem != nil || !needs.isEmpty || unmade != nil || !troubles.isEmpty {
      Section("Needs Attention") {
        if let problem = site.problem {
          LabeledContent {
            Button("Choose Folder…") { isChoosingFolder = true }
          } label: {
            Label("This site is not served", systemImage: "exclamationmark.triangle")
            Text(problem)
          }
        }
        ForEach(needs) { row(of: $0) }
        if let unmade, let server = unmade.server {
          LabeledContent {
            Button("Create") {
              Task { await model.makeDatabase(unmade.name, on: server, for: site) }
            }
            .help("Make an empty database named \(unmade.name) on \(server.title)")
          } label: {
            Label("\(unmade.text): not made yet", systemImage: "exclamationmark.triangle")
            Text("Named in the site's .env file")
          }
        }
        ForEach(troubles) { Label($0.text, systemImage: "exclamationmark.triangle") }
      }
    }
  }

  @ViewBuilder private func row(of need: SiteNeed) -> some View {
    switch need {
    case .php(let line): phpRow(line)
    case .program(let use):
      LabeledContent {
        if let offer = model.offer(forUse: use.id) {
          installButton(offer) { await model.installUse(use.id, for: site) }
        }
      } label: {
        Label(
          "\(model.title(ofUse: use.id)) is not installed",
          systemImage: "exclamationmark.triangle")
        Text(
          model.offer(forUse: use.id) == nil
            ? localized("Not installed, and not on the list of programs") : use.reason)
      }
    case .service(let service):
      LabeledContent {
        Button("Start") { Task { await service.toggle() } }
          .disabled(service.isChanging)
          .accessibilityLabel("Start \(service.title)")
        Button("Details") { model.selection = .service(service.id) }
          .accessibilityLabel("Details of \(service.title)")
      } label: {
        Label(service.title, systemImage: "exclamationmark.triangle")
        Text(service.status)
      }
    case .command(let command):
      LabeledContent {
        Button("Show Log") {
          model.show(
            log: model.logFolder.appending(path: "\(WebServer.commandID(site, command)).log"))
        }
      } label: {
        Label(
          model.trouble(of: command, in: site), systemImage: "exclamationmark.triangle")
        Text(command.command).monospaced()
      }
    }
  }

  private func phpRow(_ line: String) -> some View {
    LabeledContent {
      if let offer = model.offer(forPHP: line) {
        installButton(offer) { await model.installPHP(for: site) }
      }
    } label: {
      Label("PHP \(line) is not installed", systemImage: "exclamationmark.triangle")
      Text(
        model.offer(forPHP: line) == nil
          ? "It is not on the list of programs. Choose another version."
          : "The site answers again once it is installed.")
    }
  }

  @ViewBuilder private func installButton(
    _ offer: ServiceOffer, install: @escaping () async -> Void
  ) -> some View {
    if model.installing.contains(offer.id) {
      InstallProgress(model: model, ids: [offer.id])
    } else {
      Button("Install \(offer.title)") { Task { await install() } }
    }
  }

  @ViewBuilder private var serverSection: some View {
    if let port = site.proxy {
      Section {
        LabeledContent {
          PortField(label: localized("Port"), port: port, lowest: 1) { chosen in
            await model.change(site.name) { $0.setServerPort(chosen) }
          }
        } label: {
          Text("Port of the app")
          Text(
            """
            \(appName) gives the app this address and HTTPS, and passes requests on to \
            127.0.0.1 at this port.
            """)
        }
      } header: {
        Text("App Server")
      } footer: {
        if let advice = site.advice { Text(advice) }
      }
    } else {
      Section {
        PHPPicker(
          model: model,
          line: Binding(
            get: { site.php },
            set: { line in Task { await model.change(site.name) { $0.php = line } } }))
        if let line = site.php, !model.phpLines.contains(line) {
          phpRow(line)
        } else if site.php != nil {
          LabeledContent {
            Button("Edit .user.ini…") { model.editPHPValues(of: site) }
          } label: {
            Text("PHP values for this site")
            Text("PHP reads the file itself; a change is used within five minutes.")
          }
        }
        if model.hasNginx || site.usesNginx {
          Picker(
            "Web server",
            selection: Binding(
              get: { site.server },
              set: { server in Task { await model.change(site.name) { $0.server = server } } })
          ) {
            Text("Apache").tag(String?.none)
            Text("nginx").tag(String?.some("nginx"))
          }
        }
        if site.usesNginx, site.php != nil {
          LabeledContent {
            Button("Edit…") { isEditingRules = true }
          } label: {
            Text("Rewrite rules")
            Text(
              site.rules == nil
                ? "Every address without a file goes to index.php." : "Your own")
          }
        }
      } header: {
        Text("Language and Web Server")
      } footer: {
        if site.usesNginx { Text("nginx does not read .htaccess files.") }
      }
    }
  }

  @ViewBuilder private var connectionsSection: some View {
    Section {
      Picker(
        selection: Binding(
          get: { site.database },
          set: { link in Task { await model.change(site.name) { $0.database = link } } })
      ) {
        Text("None").tag(SiteDatabase?.none)
        ForEach(model.databaseServers) { server in
          ForEach(server.databases, id: \.self) { name in
            Text("\(name) on \(server.title)")
              .tag(SiteDatabase?.some(SiteDatabase(server: server.id, name: name)))
          }
        }
        if let link = site.database,
          !model.databaseServers.contains(where: {
            $0.id == link.server && $0.databases.contains(link.name)
          })
        {
          Text("\(link.name), server not running").tag(SiteDatabase?.some(link))
        }
      } label: {
        Text("Database")
        Text(
          """
          Your own note of the database this site uses: one of a running server. Make a new \
          one on the server's page.
          """)
      }
      if let found = model.databaseInEnv(of: site), found.link == nil || found.link != site.database
      {
        LabeledContent {
          if let link = found.link {
            Button("Use This") { Task { await model.change(site.name) { $0.database = link } } }
          } else if let server = found.server, server.isRunning {
            Button("Create") {
              Task { await model.makeDatabase(found.name, on: server, for: site) }
            }
            .help("Make an empty database named \(found.name) on \(server.title)")
          }
        } label: {
          Text("Named in the site's .env file")
          Text(
            found.link == nil && found.server?.isRunning == true
              ? localized("\(found.text): not made yet") : found.text)
        }
      }
      let lines = model.connectionLines(for: site)
      if !lines.isEmpty {
        DisclosureGroup(isExpanded: $showsValues) {
          Text(lines.joined(separator: "\n")).monospaced().textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
          LabeledContent {
            if FileManager.default.fileExists(atPath: site.folder.appending(path: ".env").path) {
              Button("Write to .env…") { isWritingEnv = true }
                .help("Put these values into the site's .env file; a copy of the file is kept")
            }
            Button("Copy") { copyText(lines.joined(separator: "\n")) }
              .help("Copy these lines for the site's .env file")
          } label: {
            Text("Values for the site's .env file")
          }
          .contentShape(.rect)
          .onTapGesture { withAnimation { showsValues.toggle() } }
        }
      }
      if let database = model.wordPressDatabase(of: site) {
        LabeledContent {
          Button("Write to wp-config.php…") { isWritingWordPress = true }
            .help("Put the database's values into wp-config.php; a copy of the file is kept")
            .confirmationDialog(
              "Write \(database.name) into wp-config.php?", isPresented: $isWritingWordPress
            ) {
              Button("Write") { model.writeWordPressConfig(of: site) }
            } message: {
              Text(
                """
                DB_NAME, DB_USER, DB_PASSWORD and DB_HOST are set to \(database.name), \
                \(database.user), no password and 127.0.0.1:\(String(database.port)). The file \
                as it is now is kept as \(model.wordPressCopyName).
                """)
            }
        } label: {
          Text("WordPress")
          Text("wp-config.php holds this site's database settings.")
        }
      }
    } header: {
      Text("Database and Connections")
    } footer: {
      Text(
        """
        The note adds the database's values to those for the .env file, and does not change \
        the site's own settings. A database of its own for each site keeps backups and \
        removal simple; Backups… on the server's page saves and restores one.
        """)
    }
  }

  @ViewBuilder private var branchesSection: some View {
    let branches = model.branches(of: site)
    if !branches.isEmpty {
      Section {
        ForEach(branches) { branch in
          LabeledContent {
            if let address = model.address(of: branch) {
              Link(address.absoluteString, destination: address).monospaced()
            }
          } label: {
            Text(branch.title ?? branch.name)
            Text(branch.folder.path)
          }
        }
      } header: {
        Text("Branches")
      } footer: {
        Text(
          """
          Each git worktree of this folder answers at its branch's name while this site is \
          started, with this site's PHP version, web server and public folder.
          """)
      }
    }
  }

  @ViewBuilder private var usesSection: some View {
    Section {
      ForEach(model.uses(of: site)) { use in
        let title = use.service?.title ?? model.title(ofUse: use.id)
        LabeledContent {
          if let service = use.service {
            StateMark(service: service)
            Button(service.isRunning ? "Stop" : "Start") { Task { await service.toggle() } }
              .disabled(service.isChanging)
              .accessibilityLabel(
                service.isRunning ? "Stop \(service.title)" : "Start \(service.title)")
          } else if let offer = model.offer(forUse: use.id) {
            installButton(offer) { await model.installUse(use.id, for: site) }
          } else {
            Text("Not installed, and not on the list of programs")
          }
          if use.canBeRemoved {
            Button("Remove") { Task { await model.removeUse(use.id, of: site) } }
              .accessibilityLabel("Remove \(title)")
          }
        } label: {
          Text(title)
          Text(use.reason)
        }
      }
      let more = model.servicesToAdd(to: site)
      if !more.isEmpty {
        LabeledContent("Another service") {
          Menu("Add") {
            ForEach(more) { service in
              Button(service.title) { Task { await model.addUse(service.id, to: site) } }
            }
          }
          .fixedSize()
        }
      }
    } header: {
      Text("Uses")
    } footer: {
      Text(
        """
        Start on this site starts these services, the web server and the site's commands, \
        and nothing else. Open in Browser does the same first when the site is not \
        running. Stop leaves a service that you started yourself, or that another started \
        site uses.
        """)
    }
  }

  @ViewBuilder private var startupSection: some View {
    Section("Startup") {
      Toggle(
        "Start when \(appName) opens",
        isOn: Binding(
          get: { site.startsAtOpen == true },
          set: { isOn in
            Task { await model.change(site.name) { $0.startsAtOpen = isOn } }
          }))
      Toggle(
        isOn: Binding(
          get: { site.sleeps == true },
          set: { isOn in
            Task { await model.change(site.name) { $0.sleeps = isOn ? true : nil } }
          })
      ) {
        Text("Sleep when unused")
        Text(
          localized(
            """
            After \(Int(model.sleepAfter / 60)) minutes without a request this site is stopped, \
            with its commands and the services only it started. The next request starts it \
            again and is answered a moment later.
            """)
            + ((site.commands ?? []).contains(where: \.isOn)
              ? " " + localized("A queue worker or a scheduler among its commands stops with it.")
              : ""))
      }
    }
  }

  @ViewBuilder private var commandsSection: some View {
    Section {
      ForEach(site.commands ?? []) { command in
        LabeledContent {
          Text(model.status(of: command, in: site))
          Button(command.isOn ? "Stop" : "Start") {
            change(command) { list in
              if let index = list.firstIndex(of: command) {
                list[index].runs = command.isOn ? nil : true
              }
            }
          }
          Button("Remove") { change(command) { $0.removeAll { $0 == command } } }
        } label: {
          Text(command.name)
          Text(command.command).monospaced()
        }
      }
      if !model.setupSteps(for: site).isEmpty {
        LabeledContent {
          Button("Set Up…") { isSettingUp = true }
        } label: {
          Text("Project setup")
          Text("The packages, the .env file and the build this folder still needs, in one go.")
        }
      }
      LabeledContent("Another command") {
        Menu("Add Command") {
          ForEach(model.suggestedCommands(for: site)) { command in
            Button {
              add(command)
            } label: {
              Text("\(command.name): \(command.command)")
              if let note = model.note(onSuggested: command) { Text(note) }
            }
          }
          Button("Other…") {
            (entryName, entryText) = ("", "")
            isAddingCommand = true
          }
        }
        .fixedSize()
      }
    } header: {
      Text("Commands")
    } footer: {
      Text(
        """
        A started command runs in the site's folder while the site is started, with \
        \(appName)'s php, composer and node. What it prints is in Logs.
        """)
    }
  }

  @ViewBuilder private var environmentSection: some View {
    Section {
      ForEach(values.keys.sorted(), id: \.self) { name in
        LabeledContent {
          ValueField(title: name, value: values[name] ?? "") { setValue($0, for: name) }
          Button("Remove") { setValue(nil, for: name) }
        } label: {
          Text(name).monospaced()
        }
      }
      LabeledContent("Another value") {
        Button("Add Value…") {
          (entryName, entryText) = ("", "")
          isAddingValue = true
        }
      }
    } header: {
      Text("Environment")
    } footer: {
      Text("Given to this site's PHP and to its commands. A value here wins over the .env file.")
    }
  }

  private var served: String {
    let by = model.server(of: site) ?? localized("the web server")
    return switch (site.isShared, model.hasPublicLink(site)) {
    case (true, true):
      localized("Running, served by \(by), shared on the local network, with a public link")
    case (true, false): localized("Running, served by \(by), shared on the local network")
    case (false, true): localized("Running, served by \(by), with a public link")
    case (false, false): localized("Running, served by \(by)")
    }
  }

  var body: some View {
    let status = model.status(of: site)
    let place = (site.folder.path(percentEncoded: false) as NSString).abbreviatingWithTildeInPath
    Page(
      title: site.label,
      summary: site.proxy.map { localized("App on port \(String($0)) in \(place)") }
        ?? site.php.map { localized("PHP \($0) site in \(place)") }
        ?? localized("Site in \(place)"),
      status: status.level == .running ? served : status.text,
      siteStatus: status, tile: model.tile(of: site)
    ) {
      if let failure = model.siteFailure {
        Section {
          Label(failure, systemImage: "exclamationmark.triangle")
        }
      }
      needsSection
      Section("Address") {
        LabeledContent {
          ValueField(title: site.name, value: site.title ?? "") { entry in
            let title = entry.trimmingCharacters(in: .whitespaces)
            Task { await model.change(site.name) { $0.title = title.isEmpty ? nil : title } }
          }
        } label: {
          Text("Name")
          Text("Shown in the sidebar in place of \(site.name).")
        }
        if let address = model.address(of: site) {
          LabeledContent("Address") {
            Link(address.absoluteString, destination: address).monospaced()
              .help("Open in the browser")
            Button("Copy") { copyText(address.absoluteString) }.help("Copy the address")
            Button("Change…") {
              newName = site.name
              isRenaming = true
            }
          }
        }
        Toggle(
          isOn: Binding(
            get: { site.isShared },
            set: { on in Task { await model.change(site.name) { $0.shared = on ? true : nil } } })
        ) {
          Text("Share on the local network")
          Text(model.sharingNote(for: site))
        }
        if site.isShared, status.level == .running, let address = model.address(of: site) {
          LabeledContent {
            QRCode(text: address.absoluteString)
          } label: {
            Text("Open on a phone")
            Text(
              """
              Point the camera of a device on the same network at the code. If its browser \
              asks to find devices on the local network, allow it. The code for the \
              certificate is in Settings, Network.
              """)
          }
        }
        PublicLinkRows(model: model, site: site)
        if model.namesWithoutAnswer.contains(site.address) {
          LabeledContent {
            Button("Open Settings…") {
              if let settings = URL(
                string:
                  "x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork")
              {
                openURL(settings)
              }
            }
          } label: {
            Label("The name is not announced yet", systemImage: "exclamationmark.triangle")
            Text(
              "Allow \(appName) under Privacy & Security, Local Network, then reopen \(appName).")
          }
        }
        CommittedField(
          title: localized("More addresses"), prompt: localized("None"),
          value: site.extraNames.joined(separator: ", "),
          detail: localized(
            """
            Other addresses that open this site, such as api.\(site.address). \
            Separate them with commas, then press Return.
            """)
        ) { entry in
          let names = AppModel.addresses(in: entry)
          Task { await model.change(site.name) { $0.extraNames = names } }
        }
      }
      Section("Folder") {
        LabeledContent("Folder") {
          Text(site.folder.path(percentEncoded: false)).textSelection(.enabled)
          Button("Show in Finder") {
            NSWorkspace.shared.activateFileViewerSelecting([site.folder])
          }
        }
        if site.proxy == nil {
          CommittedField(
            title: localized("Public folder"), prompt: localized("Whole folder"),
            value: site.webRoot ?? "",
            detail: localized(
              """
              The folder inside the site that browsers see, such as public. \
              Empty means the whole folder.
              """)
          ) { entry in
            Task { await model.change(site.name) { $0.webRoot = entry.isEmpty ? nil : entry } }
          }
        }
      }
      branchesSection
    } trailing: {
      serverSection
      connectionsSection
      usesSection
      startupSection
      commandsSection
      Section("Logs") {
        LabeledContent("Open") {
          ForEach(model.logs(of: site), id: \.self) { LogButton(model: model, file: $0) }
        }
      }
      environmentSection
      RequestsSection(model: model, site: site)
      Section {
        LabeledContent {
          Button("Duplicate…") {
            entryName = "\(site.name)-copy"
            isDuplicating = true
          }
        } label: {
          Text("Duplicate this site")
          Text("Copies the folder beside this one and serves the copy at its own address.")
        }
        LabeledContent {
          Button("Save Setup") { model.saveSetup(of: site) }
        } label: {
          Text("Save the setup in the folder")
          Text(
            """
            Writes \(AppModel.setupFile): PHP version, web server, rules, commands and the \
            names of the environment values. New Site reads it on another Mac.
            """)
        }
        LabeledContent {
          let _ = noteChanges
          Button(model.hasNote(for: site) ? "Remove the Note" : "Write a Note") {
            model.setNote(!model.hasNote(for: site), for: site)
            noteChanges += 1
          }
        } label: {
          Text("For AI agents")
          Text(
            """
            A few lines in \(AgentSkill.noteFile(in: site.folder).lastPathComponent) of this \
            folder: the site's address and the commands that tell an agent what \(appName) can do.
            """)
        }
        Button("Remove Site…", role: .destructive) { model.isRemovingSite = true }
      } footer: {
        if let work = model.siteWork { Text(work) }
      }
    }
    .pageToolbar {
      Menu("Open In", systemImage: "arrow.up.forward.app") {
        if let terminal = OpenIn.terminal {
          Button(OpenIn.name(of: terminal)) { OpenIn.open(site.folder, with: terminal) }
        }
        if let editor = OpenIn.editor {
          Button(OpenIn.name(of: editor)) { OpenIn.open(site.folder, with: editor) }
        }
        Button("Finder") { NSWorkspace.shared.activateFileViewerSelecting([site.folder]) }
        Divider()
        Button("Database") { Task { _ = await model.openDatabase(of: site) } }
          .disabled(site.database == nil)
        Button("Mail") { Task { _ = await model.openMail() } }
          .disabled(!model.services.contains { $0.kind == .mailpit })
      }
      .help("Open the site's folder, database or caught mail")
      SiteStartButton(model: model, site: site)
      Button("Open in Browser", systemImage: "safari") { Task { await model.open(site) } }
        .disabled(site.problem != nil)
        .help("Start the site if it is not running, then open it")
    }
    .fileImporter(isPresented: $isChoosingFolder, allowedContentTypes: [.folder]) { result in
      if case .success(let folder) = result {
        Task { await model.change(site.name) { $0.folder = folder } }
      }
    }
    .confirmationDialog(
      "Remove \(site.address)?", isPresented: $model.isRemovingSite
    ) {
      Button("Remove Site", role: .destructive) {
        Task { await model.removeSite(site) }
      }
    } message: {
      Text(
        """
        The site's folder, its files and its database are not touched. \
        Maintenance lists what the site leaves behind.
        """)
    }
    .alert("Duplicate \(site.address)", isPresented: $isDuplicating) {
      TextField("Name of the copy", text: $entryName)
      Button("Duplicate") {
        Task { _ = await model.duplicate(site, as: entryName) }
      }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("The copy has no database of its own yet and is not shared.")
    }
    .alert("Add a Command", isPresented: $isAddingCommand) {
      TextField("Name, such as Queue worker", text: $entryName)
      TextField("Command, such as php artisan queue:work", text: $entryText)
      Button("Add") { add(SiteCommand(name: entryName, command: entryText)) }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("One program with its arguments. It runs in the site's folder once you start it.")
    }
    .alert("Add an Environment Value", isPresented: $isAddingValue) {
      TextField("Name, such as APP_ENV", text: $entryName)
      TextField("Value", text: $entryText)
      Button("Add") { setValue(entryText, for: entryName.trimmingCharacters(in: .whitespaces)) }
      Button("Cancel", role: .cancel) {}
    }
    .sheet(isPresented: $isSettingUp) { SetupSheet(model: model, site: site) }
    .sheet(isPresented: $isEditingRules) {
      RulesSheet(model: model, site: site)
    }
    .sheet(isPresented: $isWritingEnv) {
      EnvSheet(model: model, site: site)
    }
    .alert("Change the Address of \(site.address)?", isPresented: $isRenaming) {
      TextField("New name, without .local", text: $newName)
      Button("Change Address") {
        Task { await model.rename(site, to: newName) }
      }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text(
        """
        \(site.address) stops opening this site. Change it wherever it is written, \
        such as APP_URL in the site's .env file. The folder and its files are not touched.
        """)
    }
  }
}

struct ValueField: View {
  let title: String
  let value: String
  let commit: (String) -> Void
  @State private var entry = ""
  @FocusState private var isEditing: Bool

  var body: some View {
    TextField(title, text: $entry)
      .labelsHidden()
      .monospaced()
      .multilineTextAlignment(.trailing)
      .autocorrectionDisabled()
      .focused($isEditing)
      .onAppear { entry = value }
      .onChange(of: value) { entry = value }
      .onChange(of: isEditing) { if !isEditing, entry != value { commit(entry) } }
      .onSubmit { commit(entry) }
  }
}

struct RulesSheet: View {
  let model: AppModel
  let site: Site
  @Environment(\.dismiss) private var dismiss
  @State private var rules = ""
  @State private var failure: String?

  var body: some View {
    NavigationStack {
      Form {
        Section {
          TextEditor(text: $rules)
            .font(.body.monospaced())
            .autocorrectionDisabled()
            .frame(minHeight: 180)
            .accessibilityLabel("Rewrite rules")
        } header: {
          Text("Rules inside this site's server block")
        } footer: {
          if let failure {
            Label(failure, systemImage: "exclamationmark.triangle")
          } else {
            Text("nginx checks the rules before they are used. PHP files are run by \(appName).")
          }
        }
      }
      .formStyle(.grouped)
      .navigationTitle("Rewrite Rules of \(site.address)")
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel") { dismiss() }
        }
        ToolbarItem {
          Button("Use the Default") { rules = Site.defaultRules }
        }
        ToolbarItem(placement: .confirmationAction) {
          Button("Save") {
            Task {
              let wanted = rules == Site.defaultRules ? nil : rules
              await model.change(site.name) { $0.rules = wanted }
              failure = model.siteFailure
              if failure == nil { dismiss() }
            }
          }
        }
      }
    }
    .frame(width: 560, height: 400)
    .onAppear { rules = site.rules ?? Site.defaultRules }
  }
}

struct CommittedField: View {
  let title: String
  let prompt: String
  let value: String
  var detail = ""
  let commit: (String) -> Void
  @State private var entry = ""
  @FocusState private var isEditing: Bool

  private var typed: String { entry.trimmingCharacters(in: .whitespaces) }

  var body: some View {
    LabeledContent {
      TextField(title, text: $entry, prompt: Text(prompt))
        .labelsHidden()
        .multilineTextAlignment(.trailing)
        .autocorrectionDisabled()
        .focused($isEditing)
        .onAppear { entry = value }
        .onChange(of: value) { entry = value }
        .onChange(of: isEditing) { if !isEditing, typed != value { commit(typed) } }
        .onSubmit { commit(typed) }
    } label: {
      Text(title)
      if !detail.isEmpty { Text(detail) }
    }
  }
}

struct PHPPicker: View {
  let model: AppModel
  @Binding var line: String?

  var body: some View {
    Picker("PHP", selection: $line) {
      Text("None").tag(String?.none)
      ForEach(model.phpLines, id: \.self) {
        Text(model.phpVersions[$0] ?? $0).tag(String?.some($0))
      }
      if let line, !model.phpLines.contains(line) {
        Text("\(line), not installed").tag(String?.some(line))
      }
    }
  }
}

enum SiteType: String, CaseIterable, Identifiable {
  case php = "PHP"
  case files = "Static files"
  case app = "App with its own server"

  var id: String { rawValue }

  var title: String {
    switch self {
    case .php: "PHP"
    case .files: localized("Static files")
    case .app: localized("App with its own server")
    }
  }
}

enum SiteStart: String, CaseIterable, Identifiable {
  case folder = "Existing Project"
  case template = "New Project"
  case git = "From Git"

  var id: String { rawValue }

  var title: String {
    switch self {
    case .folder: localized("Existing Project")
    case .template: localized("New Project")
    case .git: localized("From Git")
    }
  }
}

struct NewSiteSheet: View {
  let model: AppModel
  @Environment(\.dismiss) private var dismiss
  @State private var from: SiteStart
  @State private var template: SiteTemplate?
  @State private var name = ""
  @State private var folder: URL?
  @State private var parent = AppModel.settings.string(forKey: "projectsFolder")
    .map { URL(filePath: $0) }
  @State private var gitAddress = ""
  @State private var versions: [String] = []
  @State private var version: String?
  @State private var type = SiteType.php
  @State private var webRoot = ""
  @State private var php: String?
  @State private var server: String?
  @State private var port = 4100
  @State private var start = ""
  @State private var databaseServer: String?
  @State private var writesEnv = false
  @State private var isChoosingFolder = false
  @State private var isWorking = false
  @State private var suggested: Site?

  private let given: URL?

  init(
    model: AppModel, from: SiteStart = .folder, template: SiteTemplate? = .laravel,
    folder: URL? = nil
  ) {
    (self.model, given) = (model, folder)
    _from = State(initialValue: from)
    _template = State(initialValue: template)
  }

  // note: what the folder's saved setup says beyond the fields of this sheet (rules, more
  // commands, values) is kept as suggested; the fields win where they speak.
  private var draft: Site? {
    guard let folder = from == .folder ? folder : parent?.appending(path: name) else { return nil }
    guard from == .folder else { return Site(name: name, folder: folder) }
    var site = suggested ?? Site(name: name, folder: folder)
    (site.name, site.folder) = (name, folder)
    switch type {
    case .php, .files:
      (site.webRoot, site.php) = (webRoot.isEmpty ? nil : webRoot, type == .php ? php : nil)
      (site.proxy, site.server) = (nil, server)
    case .app:
      (site.webRoot, site.php, site.server, site.proxy) = (nil, nil, nil, port)
      let command = start.trimmingCharacters(in: .whitespaces)
      if command != suggested?.commands?.first?.command {
        site.commands =
          command.isEmpty ? nil : [SiteCommand(name: "Server", command: command, runs: true)]
      }
      if !command.isEmpty {
        site.environment = (site.environment ?? [:]).merging(["PORT": "\(port)"]) { $1 }
      }
    }
    return site
  }

  private var needs: (offers: [ServiceOffer], missing: [String]) {
    template.map { model.needs(of: $0) } ?? ([], [])
  }

  private var problem: String? {
    if let failure = model.siteFailure { return failure }
    if from == .template, let template, let missing = needs.missing.first {
      return localized(
        """
        \(template.title) needs \(missing), which is not on the list of programs \
        right now.
        """)
    }
    if name.isEmpty { return nil }
    if from == .folder { return draft?.problem }
    if !Site.isValidName(name) { return Site(name: name, folder: URL(filePath: "/")).problem }
    if let made = draft?.folder, FileManager.default.fileExists(atPath: made.path) {
      return localized("\(name) already exists in that folder.")
    }
    return nil
  }

  private var canAdd: Bool {
    guard draft != nil, problem == nil, !name.isEmpty, !isWorking else { return false }
    switch from {
    case .folder: return true
    case .template: return template != nil
    case .git: return !gitAddress.trimmingCharacters(in: .whitespaces).isEmpty
    }
  }

  private var confirmation: String {
    switch from {
    case .folder: localized("Add Site")
    case .template:
      needs.offers.isEmpty ? localized("Create Site") : localized("Install and Create")
    case .git: localized("Clone and Add")
    }
  }

  private var hasEnv: Bool {
    folder.map { FileManager.default.fileExists(atPath: $0.appending(path: ".env").path) }
      ?? false
  }

  @ViewBuilder private var whereSection: some View {
    Section {
      if from == .git {
        TextField(
          "Git address", text: $gitAddress, prompt: Text("https://github.com/example/shop.git")
        )
        .autocorrectionDisabled()
      }
      LabeledContent(from == .folder ? "Folder" : "Make it in") {
        Text(
          (from == .folder ? folder : parent)?.path(percentEncoded: false)
            ?? localized("None chosen")
        )
        .lineLimit(1).truncationMode(.head)
        Button("Choose…") { isChoosingFolder = true }
      }
      TextField("Name", text: $name, prompt: Text("shop"))
        .autocorrectionDisabled()
      LabeledContent("Address", value: name.isEmpty ? "name.local" : "\(name).local")
      if from == .folder, let suggested, let found = suggested.framework {
        LabeledContent("Found") {
          TileLabel(
            title: found.name, tile: Tile(mark: suggested.mark, symbol: "globe", side: 18))
        }
      }
    } footer: {
      if let work = model.siteWork {
        HStack {
          ProgressView().controlSize(.small)
          Text(work)
        }
      } else if let problem {
        Label(problem, systemImage: "exclamationmark.triangle")
      } else {
        switch from {
        case .folder:
          Text("A project that is already on this Mac. \(appName) serves it from where it is.")
        case .template: Text("Made in a new folder with the site's name.")
        case .git: Text("Cloned with the git on this Mac into a new folder with the site's name.")
        }
      }
    }
  }

  private func choice(
    _ title: String, _ tile: Tile, isOn: Bool, choose: @escaping () -> Void
  ) -> some View {
    Button(action: choose) {
      VStack(spacing: 5) {
        tile
        Text(title).font(.callout).lineLimit(1).minimumScaleFactor(0.8)
      }
      .frame(maxWidth: .infinity)
      .padding(.vertical, 8)
      .background(.tint.opacity(isOn ? 0.16 : 0), in: .rect(cornerRadius: 8))
      .overlay {
        if isOn { RoundedRectangle(cornerRadius: 8).strokeBorder(.tint, lineWidth: 1.5) }
      }
      .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(isOn ? .isSelected : [])
  }

  @ViewBuilder private var frameworkSection: some View {
    Section {
      LazyVGrid(
        columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 5), spacing: 6
      ) {
        ForEach(SiteTemplate.allCases.filter { $0.family == $0 }) { item in
          choice(
            item.title, Tile(mark: item.mark, symbol: "globe", side: 30),
            isOn: template?.family == item
          ) { template = item }
        }
        choice(
          localized("Other"), Tile(mark: "", symbol: "apple.terminal", side: 30),
          isOn: template == nil
        ) { template = nil }
      }
    } header: {
      Text("Framework")
    } footer: {
      Text(
        template?.summary
          ?? localized(
            """
            A framework that is not here is made in Terminal by its maker's own command, \
            then added as an existing project.
            """))
    }
  }

  @ViewBuilder private var webServerPicker: some View {
    if model.hasNginx {
      Picker("Web server", selection: $server) {
        Text("Apache").tag(String?.none)
        Text("nginx").tag(String?.some("nginx"))
      }
    }
  }

  @ViewBuilder private var optionsSection: some View {
    if let template, template != .html || model.hasNginx {
      Section {
        if template.family == .laravel {
          Picker("Language", selection: $template) {
            Text("PHP").tag(SiteTemplate?.some(.laravel))
            Text("Go").tag(SiteTemplate?.some(.laravelGo))
            Text("Rust").tag(SiteTemplate?.some(.laravelRust))
          }
        }
        if !versions.isEmpty {
          Picker(
            template.kinds.isEmpty
              ? "\(template.title) version" : "\(template.title) template",
            selection: $version
          ) {
            if template.kinds.isEmpty { Text("Newest").tag(String?.none) }
            ForEach(versions, id: \.self) { Text($0).tag(String?.some($0)) }
          }
        }
        if let start = template.start {
          LabeledContent("Start command") { Text(start).monospaced() }
        } else {
          if template.isPHP, !model.phpLines.isEmpty { PHPPicker(model: model, line: $php) }
          webServerPicker
        }
        if template.compiles, model.developerTools == false {
          Label(
            """
            Rust needs Apple's Command Line Tools to build, and they are not on this Mac. \
            In Terminal: xcode-select --install
            """, systemImage: "exclamationmark.triangle"
          )
          .textSelection(.enabled)
        }
        ForEach(needs.offers) { offer in
          LabeledContent(offer.title) {
            Text(
              """
              Not installed: \
              \(offer.entry.size.formatted(.byteCount(style: .file))), installed first
              """)
          }
        }
      }
    }
  }

  @ViewBuilder private var terminalSection: some View {
    Section {
      LabeledContent {
        Button("Open Terminal") {
          if let parent, let terminal = OpenIn.terminal { OpenIn.open(parent, with: terminal) }
        }
        .disabled(parent == nil || OpenIn.terminal == nil)
      } label: {
        Text("1. Open Terminal in \(parent?.lastPathComponent ?? localized("the folder"))")
        Text("The project's own folder is made inside it.")
      }
      VStack(alignment: .leading, spacing: 2) {
        Text("2. Run the framework's own command")
        Text("The one its maker gives for a new project. Let it make a folder of its own.")
          .font(.subheadline).foregroundStyle(.secondary)
      }
      Toggle(
        isOn: Binding(get: { model.usesTerminal }, set: { model.setUsesTerminal($0) })
      ) {
        Text("Use \(appName)'s tools in Terminal")
        Text(
          """
          So that npm, mix, dotnet and the others there are the ones \(appName) installed. \
          Open a new Terminal window after switching it on.
          """)
      }
      LabeledContent {
        Button("Choose Folder…") {
          from = .folder
          isChoosingFolder = true
        }
      } label: {
        Text("3. Add the folder it made")
        Text("As an existing project: \(appName) reads the folder and fills in the rest.")
      }
    } header: {
      Text("In Terminal")
    }
  }

  @ViewBuilder private var typeSection: some View {
    Section {
      Picker("Type", selection: $type) {
        ForEach(SiteType.allCases) { Text($0.title).tag($0) }
      }
      if type == .app {
        TextField("Port of the app", value: $port, format: .number.grouping(.never))
        TextField("Start command", text: $start, prompt: Text("None: I start it myself"))
          .autocorrectionDisabled()
      } else {
        TextField("Public folder", text: $webRoot, prompt: Text("Whole folder"))
          .autocorrectionDisabled()
        if type == .php { PHPPicker(model: model, line: $php) }
        webServerPicker
      }
    } footer: {
      Text(
        type == .app
          ? """
          \(appName) gives the app its address and HTTPS. A start command runs in the \
          folder with PORT set to the port.
          """
          : """
          The public folder is the folder inside the site that the browser sees, \
          such as public.
          """)
    }
  }

  private var keepsItsOwnData: Bool { from == .template && template?.takesPostgreSQL == true }

  private var databaseServers: [ServiceModel] {
    model.databaseServers.filter { !keepsItsOwnData || $0.kind == .postgresql }
  }

  @ViewBuilder private var databaseSection: some View {
    if !databaseServers.isEmpty {
      Section {
        Picker("Database", selection: $databaseServer) {
          Text("None").tag(String?.none)
          ForEach(databaseServers) { server in
            Text("New database on \(server.title)").tag(String?.some(server.id))
          }
        }
        if from == .folder, databaseServer != nil, hasEnv {
          Toggle(isOn: $writesEnv) {
            Text("Write the connection to .env")
            Text(
              """
              The database, mail and cache lines. The file as it is now is kept beside it \
              as \(model.envCopyName).
              """)
          }
        }
      } footer: {
        if databaseServers.contains(where: { $0.id == databaseServer }), !name.isEmpty {
          Text(
            """
            Named \(Connections.databaseName(for: name)). \
            The server is started if it is not running.
            """)
        } else if keepsItsOwnData, template?.family == .laravel {
          Text(
            """
            Laravel keeps sessions, cache and queue in PostgreSQL. With None the site keeps \
            them without a database, and its own tables are not made.
            """)
        } else if keepsItsOwnData {
          Text("With None the site keeps its data in SQLite, in its own folder.")
        }
      }
    }
  }

  private func add() async {
    isWorking = true
    defer { isWorking = false }
    let database = databaseServers.first { $0.id == databaseServer }
    var isDone = false
    switch from {
    case .folder:
      guard let draft else { return }
      isDone = await model.addSite(
        draft, newDatabaseOn: database, writingEnv: writesEnv && hasEnv && database != nil)
    case .git:
      guard let parent else { return }
      isDone = await model.createSite(
        named: name, from: .git(gitAddress), in: parent, php: php, server: server,
        newDatabaseOn: database)
    case .template:
      guard let parent, let template else { return }
      isDone = await model.createSite(
        named: name, from: .template(template, version: version), in: parent, php: php,
        server: server,
        newDatabaseOn: template.isPHP || keepsItsOwnData ? database : nil)
    }
    if isDone { dismiss() }
  }

  private func read(_ chosen: URL) {
    let suggestion = model.suggestion(for: chosen)
    suggested = suggestion
    if FileManager.default.fileExists(atPath: chosen.appending(path: AppModel.setupFile).path) {
      server = suggestion.server
    }
    folder = chosen
    if name.isEmpty { name = suggestion.name }
    webRoot = suggestion.webRoot ?? ""
    php = suggestion.php
    type = suggestion.proxy != nil ? .app : suggestion.php != nil ? .php : .files
    port = suggestion.proxy ?? model.nextAppPort()
    start = suggestion.commands?.first?.command ?? ""
  }

  private var form: some View {
    Form {
      whereSection
      switch from {
      case .folder:
        typeSection
        databaseSection
      case .template:
        frameworkSection
        if let template {
          optionsSection
          if template.isPHP || keepsItsOwnData { databaseSection }
        } else {
          terminalSection
        }
      case .git: databaseSection
      }
    }
    .formStyle(.grouped)
  }

  var body: some View {
    NavigationStack {
      VStack(spacing: 0) {
        Picker("Start from", selection: $from) {
          ForEach(SiteStart.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .disabled(isWorking)
        form
      }
      .navigationTitle("Add New Site")
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel") { dismiss() }.disabled(isWorking)
        }
        ToolbarItem(placement: .confirmationAction) {
          Button(confirmation) { Task { await add() } }.disabled(!canAdd)
        }
      }
      .fileImporter(isPresented: $isChoosingFolder, allowedContentTypes: [.folder]) { result in
        guard case .success(let chosen) = result else { return }
        if from == .folder { read(chosen) } else { parent = chosen }
      }
    }
    .fileDialogDefaultDirectory(
      AppModel.settings.string(forKey: "projectsFolder").map { URL(filePath: $0) }
    )
    .frame(width: 560, height: 700)
    .onAppear {
      model.clearSiteFailure()
      port = model.nextAppPort()
      php = model.phpLines.first
      let settings = AppModel.settings
      if model.hasNginx, settings.string(forKey: "newSiteServer") == "nginx" { server = "nginx" }
      let wanted = settings.string(forKey: "newSiteDatabase")
      databaseServer = model.databaseServers.first { $0.id == wanted }?.id
      if let given { read(given) }
    }
    .onChange(of: from) { model.clearSiteFailure() }
    .onChange(of: template) { model.clearSiteFailure() }
    .onChange(of: name) { model.clearSiteFailure() }
    .task {
      if !runsTests {
        model.developerTools = await Task.detached { Setup.hasDeveloperTools }.value
      }
    }
    .task(id: "\(from) \(template?.rawValue ?? "")") {
      (versions, version) = ([], nil)
      if from == .template, let template {
        versions = await SiteSource.versions(of: template)
        if !template.kinds.isEmpty { version = versions.first }
      }
    }
    .interactiveDismissDisabled(isWorking)
  }
}
