import Core
import SwiftUI

struct AddServiceSheet: View {
  let model: AppModel
  let adding: Adding
  @Environment(\.dismiss) private var dismiss
  @State private var search = ""
  @State private var chosen: [String: String] = [:]

  private func matches(_ program: ProgramOffer) -> Bool {
    search.isEmpty
      || ([program.kind.name, program.kind.summary] + program.offers.map(\.title))
        .contains { $0.localizedCaseInsensitiveContains(search) }
  }

  var body: some View {
    let all = model.programs(for: adding)
    let groups = ServiceKind.grouped(all.filter(matches), by: \.kind)
    NavigationStack {
      Group {
        if all.allSatisfy(\.offers.isEmpty) {
          ContentUnavailableView(
            "Nothing to Add",
            systemImage: model.hasCatalog ? "checkmark.circle" : "tray",
            description: Text(
              !model.hasCatalog
                ? "The list of programs could not be read. \(appName) tries again in a few minutes."
                : adding == .service
                  ? "Every service on the list is installed."
                  : "Every language on the list is installed."
            )
          )
        } else if groups.isEmpty {
          ContentUnavailableView.search(text: search)
        } else {
          Form {
            if let failure = model.installFailure {
              Section { Label(failure, systemImage: "exclamationmark.triangle") }
            }
            ForEach(groups, id: \.title) { group in
              Section(group.title) { ForEach(group.items, content: row) }
            }
          }
          .formStyle(.grouped)
        }
      }
      .navigationTitle(adding == .service ? "Add Service" : "Add Language")
      .searchable(text: $search)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("Done") { dismiss() }
        }
      }
    }
    .frame(width: 520, height: 560)
  }

  private func row(_ program: ProgramOffer) -> some View {
    let coming = program.offers.map(\.id).filter(model.installing.contains)
    let offer = program.offers.first { $0.id == chosen[program.id] } ?? program.first
    return LabeledContent {
      if !coming.isEmpty {
        InstallProgress(model: model, ids: coming)
      } else if let offer {
        if program.offers.count > 1 {
          Picker(
            "Version of \(program.kind.name)",
            selection: Binding(get: { offer.id }, set: { chosen[program.id] = $0 })
          ) {
            ForEach(program.offers) { offer in
              Text(offer.kind.line(ofVersion: offer.entry.version)).tag(offer.id)
            }
          }
          .labelsHidden().fixedSize()
        }
        Button("Get") {
          Task { await model.install(offer) }
        }
        .accessibilityLabel("Get \(offer.title)")
      } else {
        Text("Installed")
      }
    } label: {
      HStack(spacing: 10) {
        Tile(program.kind, side: 28)
        VStack(alignment: .leading) {
          Text(program.offers.count == 1 ? offer?.title ?? "" : program.kind.name)
          if let offer {
            Text(
              "\(offer.entry.version) · \(offer.entry.size.formatted(.byteCount(style: .file)))"
                + (model.companion(of: offer).map { localized(", with \($0.title)") } ?? "")
            )
            .font(.subheadline).foregroundStyle(.secondary)
            if let note = model.extensionNote(of: offer) {
              Text(note).font(.subheadline).foregroundStyle(.secondary)
            }
          }
          if !program.installed.isEmpty {
            HStack(spacing: 4) {
              Image(systemName: "checkmark").imageScale(.small).accessibilityHidden(true)
              Text("Installed: \(program.installed.formatted())")
            }
            .font(.subheadline).foregroundStyle(.secondary)
          }
        }
      }
    }
  }
}
