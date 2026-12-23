import Core
import SwiftUI

struct PHPView: View {
  @Bindable var model: AppModel
  let line: String

  var body: some View {
    let version = model.phpVersions[line] ?? line
    let users = model.sites.filter { $0.php == line }.map(\.address)
    let isNewest = model.phpLines.first == line
    Page(
      title: "PHP \(line)", summary: ServiceKind.php.summary,
      status: users.isEmpty
        ? localized("Not used by any site") : localized("Used by \(users.count) of your sites"),
      tile: Tile(.php)
    ) {
      Section("Version") {
        LabeledContent("Version") {
          Text(version)
          UpdateButton(model: model, kind: .php, version: version)
        }
        LabeledContent(
          "Used by", value: users.isEmpty ? localized("No site") : users.formatted())
        LabeledContent("Log") {
          LogButton(file: model.logFolder.appending(path: "php-\(line).log"))
        }
      }
      RemoveVersionSection(model: model, kind: .php, version: version)
      Section {
        LabeledContent(
          "Commands",
          value: (["php", "composer"].prefix(model.composerVersion == nil ? 1 : 2).flatMap {
            isNewest ? [$0, "\($0)\(line)"] : ["\($0)\(line)"]
          }).formatted())
        if let composer = model.composerVersion {
          LabeledContent("Composer") {
            Text(composer)
            UpdateButton(model: model, kind: .composer, version: composer)
          }
        }
      } header: {
        Text("Terminal")
      } footer: {
        if !isNewest, let newest = model.phpLines.first {
          Text("php and composer without a number run PHP \(newest), the newest one installed.")
        }
      }
    } trailing: {
      Section {
        ForEach(model.extensions(ofPHP: line), id: \.self) { name in
          Toggle(
            PHP.extensionNames[name] ?? name,
            isOn: Binding(
              get: { model.phpOptions.uses(name, in: line) },
              set: { model.phpOptions.set(name, on: $0, in: line) }))
        }
        LabeledContent {
          Button("Edit php.ini…") {
            let file = model.extraSettings(ofPHP: line)
            let editor =
              OpenIn.editor ?? URL(filePath: "/System/Applications/TextEdit.app")
            OpenIn.open(file, with: editor)
          }
        } label: {
          Text("Your own settings")
          Text("Lines in php-extra.ini come last. They are used when you come back to \(appName).")
        }
      } header: {
        Text("Extensions and Settings of PHP \(line)")
      } footer: {
        if let note = model.extensionNote(ofPHP: line) { Text(note) }
      }
      Section {
        choice(
          "Upload limit", $model.phpOptions.uploadMegabytes, [8, 64, 256, 1024], localized("MB"))
        choice(
          "Memory limit", $model.phpOptions.memoryMegabytes, [128, 256, 512, 1024, 2048],
          localized("MB"))
        choice(
          "Longest request", $model.phpOptions.longestRequestSeconds, [30, 60, 120, 300, 900],
          localized("seconds"))
        Toggle("Show errors in the browser", isOn: $model.phpOptions.showsErrors)
        Picker("Xdebug", selection: $model.phpOptions.usesXdebug) {
          Text("Off").tag(false)
          Text("When a request asks").tag(true)
        }
      } header: {
        Text("Settings")
      } footer: {
        Text(
          "These apply to every PHP version, in sites and in Terminal. Xdebug connects to an editor that listens on port 9003."
        )
      }
    }
    .pageToolbar()
  }

  func choice(
    _ title: LocalizedStringKey, _ value: Binding<Int>, _ offered: [Int], _ unit: String
  ) -> some View {
    Picker(title, selection: value) {
      ForEach(Set(offered + [value.wrappedValue]).sorted(), id: \.self) {
        Text(verbatim: "\($0) \(unit)").tag($0)
      }
    }
  }
}
