import Core
import SwiftUI

struct WelcomeView: View {
  let model: AppModel
  @State private var changed: Set<String> = []
  @AppStorage("language", store: AppModel.settings) private var language = ""

  private var rows: [ServiceOffer] { model.basics + model.moreToStartWith }
  private var chosen: [ServiceOffer] { rows.filter(isOn) }

  private func isOn(_ offer: ServiceOffer) -> Bool {
    model.basics.contains { $0.id == offer.id } != changed.contains(offer.id)
  }

  var body: some View {
    Page(
      title: localized("Welcome to \(appName)"),
      summary: localized("Sites, servers and languages for the work on this Mac"),
      status: localized("Nothing is installed yet"),
      tile: Tile(mark: "", symbol: "house", tint: .blue)
    ) {
      Section {
        LanguagePicker()
          .disabled(!model.installing.isEmpty)
          .onChange(of: language) { model.reopen() }
      } footer: {
        Text("\(appName) opens again in the language you choose.")
      }
      if !model.basics.isEmpty {
        Section {
          LabeledContent {
            if model.installing.isEmpty {
              Button("Install") {
                Task { await model.install(chosen) }
              }
              .buttonStyle(.borderedProminent)
              .keyboardShortcut(.defaultAction)
              .disabled(chosen.isEmpty)
            } else {
              InstallProgress(model: model, ids: Array(model.installing))
            }
          } label: {
            Text(model.installing.isEmpty ? "Install what is switched on" : "Installing…")
            if !chosen.isEmpty {
              Text(
                """
                \(chosen.map(\.entry.size).reduce(0, +).formatted(.byteCount(style: .file))) to \
                download. Add or remove any of these later.
                """)
            }
          }
        } footer: {
          if let failure = model.installFailure {
            Label(failure, systemImage: "exclamationmark.triangle")
          } else {
            Text("Nothing asks for a password. Everything stays inside \(appName)'s own folder.")
          }
        }
      }
      Section("Start With") {
        ForEach(rows) { offer in
          Toggle(
            isOn: Binding(
              get: { isOn(offer) }, set: { _ in changed.formSymmetricDifference([offer.id]) })
          ) {
            Text(offer.title)
            Text(offer.kind.summary)
          }
          .disabled(!model.installing.isEmpty)
        }
        if model.basics.isEmpty {
          Text("The list of programs is not on this Mac. Add a service with the plus button.")
            .foregroundStyle(.secondary)
        }
      }
    } trailing: {
      Section("Good to Know") {
        note(
          "Every site's address ends in .local",
          """
          A site opens at an address such as shop.local, over HTTPS, on this Mac only \
          until you share it.
          """)
        note(
          "Browsers ask for the Local Network permission",
          """
          Chrome, Brave, Firefox and other browsers need it to open a .local address; \
          Safari does not. Allow it when the browser asks, or later in System Settings, \
          Privacy & Security, Local Network.
          """)
        note(
          "\(appName) asks for the same permission once",
          """
          macOS announces a site's name for an app only after you allow it. \
          The question comes with the first site.
          """)
        note(
          "The HTTPS certificate is made on this Mac",
          """
          Trusting it takes one Touch ID or password prompt, on Home. \
          Its private key never leaves this Mac.
          """)
      }
    }
    .pageToolbar()
  }

  private func note(_ title: LocalizedStringKey, _ detail: LocalizedStringKey) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(title)
      Text(detail).font(.callout).foregroundStyle(.secondary)
    }
  }
}

struct RemoveVersionSection: View {
  let model: AppModel
  let kind: ServiceKind
  let version: String
  @State private var isConfirming = false

  private var title: String { "\(kind.name) \(kind.line(ofVersion: version))" }
  private var users: [String] { model.users(of: kind, version: version) }

  var body: some View {
    Section {
      Button("Remove \(title)…", role: .destructive) { isConfirming = true }
        .disabled(!model.canRemove(kind, version: version))
    } footer: {
      if !model.canRemove(kind, version: version) {
        Text(
          kind == .apache
            ? "Apache serves every site. Remove the sites first."
            : "Used by \(users.formatted()). Move them to Apache first.")
      }
    }
    .confirmationDialog("Remove \(title)?", isPresented: $isConfirming) {
      Button("Remove", role: .destructive) {
        Task { await model.remove(kind, version: version) }
      }
    } message: {
      Text(
        (users.isEmpty
          ? ""
          : localized("Used by \(users.formatted()): they stop working until it is back.") + " ")
          + localized(
            """
            The program is removed. Its data and settings stay and are used again when \
            \(title) is installed again.
            """)
          + (kind.category == .database || kind == .mongodb
            ? " " + localized("A copy of each database is saved in Backups first.") : ""))
    }
  }
}
