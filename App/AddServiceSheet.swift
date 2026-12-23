import Core
import SwiftUI

struct AddServiceSheet: View {
  let model: AppModel
  let adding: Adding
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    let offers = model.offers(for: adding)
    NavigationStack {
      Group {
        if offers.isEmpty {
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
        } else {
          Form {
            Section {
              ForEach(offers) { offer in
                LabeledContent {
                  if model.installing.contains(offer.id) {
                    InstallProgress(model: model, ids: [offer.id])
                  } else {
                    Button("Get") {
                      Task { await model.install(offer) }
                    }
                    .accessibilityLabel("Get \(offer.title)")
                  }
                } label: {
                  HStack(spacing: 10) {
                    Tile(offer.kind, side: 28)
                    VStack(alignment: .leading) {
                      Text(offer.title)
                      Text(
                        "\(offer.entry.version) · \(offer.entry.size.formatted(.byteCount(style: .file)))"
                          + (model.companion(of: offer).map { localized(", with \($0.title)") }
                            ?? "")
                      )
                      .font(.subheadline).foregroundStyle(.secondary)
                      if let note = model.extensionNote(of: offer) {
                        Text(note).font(.subheadline).foregroundStyle(.secondary)
                      }
                    }
                  }
                }
              }
            } footer: {
              if let failure = model.installFailure {
                Label(failure, systemImage: "exclamationmark.triangle")
              }
            }
          }
          .formStyle(.grouped)
        }
      }
      .navigationTitle(adding == .service ? "Add Service" : "Add Language")
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("Done") { dismiss() }
        }
      }
    }
    .frame(width: 460, height: 360)
  }
}
