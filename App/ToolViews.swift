import AppKit
import Core
import SwiftUI

struct ToolView: View {
  let model: AppModel
  let kind: ServiceKind

  var body: some View {
    if let program = model.toolPrograms[kind.id] {
      WebToolView(model: model, kind: kind, program: program)
    } else {
      ContentUnavailableView {
        Label {
          Text(kind.name)
        } icon: {
          Tile(kind, side: 56)
        }
      } description: {
        Text("\(kind.summary). Not installed yet.")
        if let failure = model.installFailure { Text(failure) }
      } actions: {
        if let offer = model.offers.first(where: { $0.kind == kind }) {
          if model.installing.contains(offer.id) {
            InstallProgress(model: model, ids: [offer.id])
          } else {
            Button("Get \(offer.title)") {
              Task { await model.install(offer) }
            }
            .help(
              """
              Version \(offer.entry.version), \
              \(offer.entry.size.formatted(.byteCount(style: .file)))
              """)
          }
        } else {
          Text("\(kind.name) is not on this version's list of programs.")
            .foregroundStyle(.secondary)
        }
      }
      .navigationTitle(kind.name)
      .navigationSubtitle("Not installed")
      .pageToolbar()
    }
  }
}

struct WebToolView: View {
  let model: AppModel
  let kind: ServiceKind
  let program: InstalledProgram
  @State private var didNotOpen = false

  private var canOpen: Bool {
    model.webTool(kind) != nil && model.webService != nil
      && (kind != .phpMyAdmin || model.canOpenPHPMyAdmin)
  }

  var body: some View {
    Page(title: kind.name, summary: kind.summary, tile: Tile(kind)) {
      UpdateSection(model: model, kind: kind, version: program.version)
      if let tool = model.webTool(kind), model.webService != nil {
        Section {
          LabeledContent("Address") {
            if let address = model.address(of: tool) {
              Link(address.absoluteString, destination: address).monospaced()
                .help("Open in the browser")
              CopyButton(text: address.absoluteString)
            }
          }
          LabeledContent("Reachable from", value: localized("This Mac only"))
          LabeledContent(
            "Sign-in",
            value: kind == .phpCacheAdmin
              ? localized("None") : localized("None; each server opens as its own managing user"))
        } footer: {
          if didNotOpen {
            Label(
              "\(kind.name) did not open. See Apache's page for the reason.",
              systemImage: "exclamationmark.triangle")
          } else if kind == .phpMyAdmin, !model.canOpenPHPMyAdmin {
            Text("Start MySQL or MariaDB to open phpMyAdmin.")
          }
        }
        if kind == .phpMyAdmin, model.toolPrograms["adminer"] != nil {
          Section {
            Toggle(
              isOn: Binding(
                get: { model.opensInPHPMyAdmin }, set: { model.opensInPHPMyAdmin = $0 })
            ) {
              Text("Open MySQL and MariaDB databases in phpMyAdmin")
              Text("Switched off, a database server's page opens them in Adminer.")
            }
          }
        }
        Section {
          CommittedField(
            title: localized("More addresses"), prompt: localized("None"),
            value: (model.toolNames[kind.id] ?? []).joined(separator: ", "),
            detail: localized(
              """
              Other addresses that open \(kind.name), such as db.local. \
              Separate them with commas, then press Return.
              """)
          ) { entry in
            let names = entry.split { ", ،，、".contains($0) }.map {
              $0.hasSuffix(".local") ? String($0) : "\($0).local"
            }
            Task { await model.setNames(names, of: kind) }
          }
        } footer: {
          if let failure = model.toolFailure {
            Label(failure, systemImage: "exclamationmark.triangle")
          }
        }
      } else {
        Section {
          Label(
            "\(kind.name) runs on PHP behind Apache. Add both with Add Service.",
            systemImage: "exclamationmark.triangle")
        }
      }
    } trailing: {
      Section("Version") {
        LabeledContent("Version", value: program.version)
        if let line = model.webTool(kind)?.php { LabeledContent("Runs on", value: "PHP \(line)") }
      }
      RemoveVersionSection(model: model, kind: kind, version: program.version)
    }
    .pageToolbar {
      Button("Open \(kind.name)", systemImage: "safari") {
        Task {
          let address =
            kind == .phpMyAdmin
            ? await model.phpMyAdminLink() : await model.address(ofTool: kind)
          didNotOpen = address.map { !OpenIn.browse($0) } ?? true
        }
      }
      .disabled(!canOpen)
    }
  }
}
