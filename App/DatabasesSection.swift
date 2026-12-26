import AppKit
import Core
import SwiftUI

struct DatabasesSection: View {
  let service: ServiceModel
  var tool = "Adminer"
  var open: ((String?) async -> Bool)?
  @State private var openFailed = false
  @State private var isNaming = false
  @State private var newName = ""
  @State private var importTarget: String?
  @State private var isImporting = false
  @State private var userTarget: String?
  @State private var userName = ""
  @State private var userPassword = ""
  @State private var backupTarget: String?

  private var isSQL: Bool { service.database?.isSQL != false }

  private var isRunning: Bool {
    if case .running = service.state { true } else { false }
  }

  var body: some View {
    Section {
      if !isRunning {
        Text("Start \(service.title) to see its databases.").foregroundStyle(.secondary)
      } else if service.databases.isEmpty {
        Text(
          isSQL
            ? "No databases yet."
            : "No databases yet. \(service.kind.name) makes one when a site first writes to it."
        )
        .foregroundStyle(.secondary)
      }
      if isRunning {
        ForEach(service.databases, id: \.self) { name in
          LabeledContent(name) {
            Menu("Actions for \(name)", systemImage: "ellipsis.circle") {
              if let open {
                Button("Open in \(tool)") { Task { openFailed = !(await open(name)) } }
              }
              if isSQL {
                Button("Import Dump…") {
                  importTarget = name
                  isImporting = true
                }
              }
              Button("Backups…") { backupTarget = name }
              Button("Export Dump…") { backUp(name) }
              if isSQL {
                Button("Add User…") {
                  (userName, userPassword) = ("", "")
                  userTarget = name
                }
              }
            }
            .labelStyle(.iconOnly)
            .menuStyle(.borderlessButton)
            .fixedSize()
          }
        }
      }
    } header: {
      HStack {
        Text("Databases")
        if service.isWorkingOnDatabases { ProgressView().controlSize(.small) }
        Spacer()
        if let open {
          Button("Open in \(tool)") { Task { openFailed = !(await open(nil)) } }
            .disabled(!isRunning)
        }
        if isSQL {
          Button("New Database…") {
            newName = ""
            isNaming = true
          }
          .disabled(!isRunning)
        }
      }
    } footer: {
      if let failure = service.databaseFailure {
        Label(failure, systemImage: "exclamationmark.triangle")
      } else if openFailed {
        Label(
          tool == "Adminer"
            ? "Adminer needs Apache and PHP. Add them with Add Service."
            : "\(tool) did not open the database. Its log is on its page under Services.",
          systemImage: "exclamationmark.triangle")
      }
    }
    .disabled(service.isWorkingOnDatabases)
    .alert("New Database", isPresented: $isNaming) {
      TextField("Name", text: $newName)
      Button("Create") {
        Task { await service.createDatabase(newName) }
      }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("Letters, digits and underscores.")
    }
    .alert(
      "Add a User for \(userTarget ?? "")",
      isPresented: Binding(get: { userTarget != nil }, set: { if !$0 { userTarget = nil } })
    ) {
      TextField("User", text: $userName)
      SecureField("Password", text: $userPassword)
      Button("Add") {
        if let userTarget {
          Task { await service.addUser(userName, password: userPassword, for: userTarget) }
        }
      }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("The user gets every right on this database. A user that exists gets this password.")
    }
    .sheet(
      isPresented: Binding(get: { backupTarget != nil }, set: { if !$0 { backupTarget = nil } })
    ) {
      if let backupTarget { BackupsSheet(service: service, database: backupTarget) }
    }
    .fileImporter(isPresented: $isImporting, allowedContentTypes: [.item]) { result in
      if case .success(let file) = result, let name = importTarget {
        Task { await service.loadDump(file, into: name) }
      }
    }
  }

  private func backUp(_ name: String) {
    let panel = NSSavePanel()
    panel.nameFieldStringValue = "\(name)\(service.database?.backupSuffix ?? ".sql.gz")"
    if panel.runModal() == .OK, let file = panel.url {
      Task { await service.saveDump(of: name, to: file) }
    }
  }
}

struct BackupsSheet: View {
  let service: ServiceModel
  let database: String
  @Environment(\.dismiss) private var dismiss
  @State private var restoring: Backup?
  @State private var trashing: Backup?

  private var backups: [Backup] { service.backups[database] ?? [] }

  var body: some View {
    NavigationStack {
      Form {
        Section {
          if backups.isEmpty { Text("No backups yet.").foregroundStyle(.secondary) }
          ForEach(backups) { backup in
            LabeledContent {
              Button("Restore…") { restoring = backup }
              Menu("More for this backup", systemImage: "ellipsis.circle") {
                Button("Show in Finder") {
                  NSWorkspace.shared.activateFileViewerSelecting([backup.file])
                }
                Button("Move to Trash…", role: .destructive) { trashing = backup }
              }
              .labelStyle(.iconOnly)
              .menuStyle(.borderlessButton)
              .fixedSize()
            } label: {
              Text(backup.date.formatted(date: .abbreviated, time: .standard))
              Text(
                backup.file.lastPathComponent.contains("before-restore")
                  ? localized(
                    "Saved before a restore, \(backup.size.formatted(.byteCount(style: .file)))")
                  : backup.size.formatted(.byteCount(style: .file)))
            }
          }
        } header: {
          HStack {
            Text("Backups of \(database)")
            if service.isWorkingOnDatabases { ProgressView().controlSize(.small) }
          }
        } footer: {
          if let failure = service.databaseFailure {
            Label(failure, systemImage: "exclamationmark.triangle")
          } else {
            Text(
              """
              Restore replaces the whole database with the backup. \
              What is in it now is saved as a backup first.
              """)
          }
        }
      }
      .formStyle(.grouped)
      .disabled(service.isWorkingOnDatabases)
      .navigationTitle("Backups")
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Done") { dismiss() }
        }
        ToolbarItem(placement: .confirmationAction) {
          Button("Back Up Now") { Task { await service.backUp(database) } }
            .disabled(service.isWorkingOnDatabases)
        }
      }
      .confirmationDialog(
        "Restore \(database) from this backup?",
        isPresented: Binding(get: { restoring != nil }, set: { if !$0 { restoring = nil } })
      ) {
        Button("Restore", role: .destructive) {
          if let restoring { Task { await service.restore(restoring, into: database) } }
        }
      } message: {
        Text("Everything in \(database) is replaced. Its present state is saved first.")
      }
      .confirmationDialog(
        "Move this backup to the Trash?",
        isPresented: Binding(get: { trashing != nil }, set: { if !$0 { trashing = nil } }),
        presenting: trashing
      ) { backup in
        Button("Move to Trash", role: .destructive) { service.moveToTrash(backup, of: database) }
      } message: { backup in
        Text(
          """
          The backup of \(database) from \(backup.date.formatted(date: .abbreviated, time: .standard)) \
          goes into the Trash. The database is not touched.
          """)
      }
    }
    .frame(width: 520, height: 420)
    .onAppear { service.refreshBackups(of: database) }
  }
}
