import Core
import SwiftUI

struct EnvSheet: View {
  let model: AppModel
  let site: Site
  @Environment(\.dismiss) private var dismiss
  @State private var left: Set<String>
  @State private var failure: String?

  init(model: AppModel, site: Site) {
    (self.model, self.site) = (model, site)
    _left = State(initialValue: Set(model.storeGroups(for: site).map(\.title)))
  }

  private var copyName: String {
    Connections.copy(of: site.folder.appending(path: ".env"), named: model.envCopyName)
      .lastPathComponent
  }

  private func words(_ result: (text: String, changed: [String], added: [String])) -> String {
    let parts =
      (result.changed.isEmpty ? [] : [localized("Changes \(result.changed.formatted()).")])
      + (result.added.isEmpty ? [] : [localized("Adds \(result.added.formatted()).")])
    return parts.isEmpty
      ? localized("The file already has these values.") : parts.joined(separator: " ")
  }

  var body: some View {
    let groups = model.connectionGroups(for: site) + model.storeGroups(for: site)
    let text =
      (try? String(contentsOf: site.folder.appending(path: ".env"), encoding: .utf8)) ?? ""
    let chosen = groups.filter { !left.contains($0.title) }.flatMap(\.lines)
    let result = Connections.merge(chosen, into: text)
    Form {
      Section {
        ForEach(groups, id: \.title) { group in
          Toggle(
            isOn: Binding(
              get: { !left.contains(group.title) },
              set: { if $0 { left.remove(group.title) } else { left.insert(group.title) } })
          ) {
            Text(group.title)
            Text(words(Connections.merge(group.lines, into: text)))
          }
        }
        if let failure { Label(failure, systemImage: "exclamationmark.triangle") }
      } header: {
        Text("Write to \(site.folder.lastPathComponent)/.env")
      } footer: {
        Text(
          """
          A line that names one of these keys, also as a comment, gets the new value; the \
          other keys go to the end. Nothing else in the file changes. The file as it is \
          now is kept beside it as \(copyName), and no earlier copy is overwritten. \
          A search, document or file store starts switched off: its lines can replace \
          the keys of a real account.
          """)
      }
    }
    .formStyle(.grouped)
    .frame(width: 520)
    .fixedSize(horizontal: false, vertical: true)
    .safeAreaInset(edge: .bottom) {
      HStack {
        Spacer()
        Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
        Button("Write") {
          do {
            try Connections.write(chosen, toEnvOf: site.folder, copyNamed: model.envCopyName)
            dismiss()
          } catch {
            failure = error.localizedDescription
          }
        }
        .keyboardShortcut(.defaultAction)
        .disabled((result.changed + result.added).isEmpty)
      }
      .padding()
    }
  }
}
