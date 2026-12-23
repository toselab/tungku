import Core
import SwiftUI

struct NodeView: View {
  let model: AppModel
  let version: String

  var body: some View {
    let line = ServiceKind.node.line(ofVersion: version)
    let tools = ["node", "npm", "npx"]
    let isNewest = model.nodeVersions.first == version
    Page(
      title: "Node.js \(line)", summary: ServiceKind.node.summary,
      status: localized("With npm and npx"), tile: Tile(.node)
    ) {
      Section("Version") {
        LabeledContent("Version") {
          Text(version)
          UpdateButton(model: model, kind: .node, version: version)
        }
        LabeledContent("Comes with", value: localized("npm and npx"))
      }
    } trailing: {
      Section {
        LabeledContent(
          "Commands",
          value: ((isNewest ? tools : []) + tools.map { "\($0)\(line)" }).formatted())
      } header: {
        Text("Terminal")
      } footer: {
        Text(
          """
          For front-end builds in a site's folder, such as npm install and npm run build, \
          and for a site of the type App with its own server.
          """)
      }
      RemoveVersionSection(model: model, kind: .node, version: version)
    }
    .pageToolbar()
  }
}

struct RuntimeView: View {
  let model: AppModel
  let kind: ServiceKind
  let version: String

  private var note: String? {
    switch kind {
    case .python:
      localized(
        """
        The plain commands follow a project's .python-version file. Packages go into a \
        project's own environment: python3 -m venv .venv.
        """)
    case .ruby:
      localized(
        """
        The plain commands follow a project's .ruby-version file. Gems are kept apart from \
        Ruby, so an update keeps them.
        """)
    case .elixir:
      model.runtimeVersions.first { $0.kind == .erlang }
        .map { localized("Runs on Erlang \($0.version).") }
        ?? localized("Elixir needs Erlang: add it from the Add menu.")
    default: nil
    }
  }

  var body: some View {
    let line = kind.line(ofVersion: version)
    Page(
      title: "\(kind.name) \(line)", summary: kind.summary,
      status: localized("In Terminal and in a site's commands"), tile: Tile(kind)
    ) {
      Section("Version") {
        LabeledContent("Version") {
          Text(version)
          UpdateButton(model: model, kind: kind, version: version)
        }
      }
    } trailing: {
      Section {
        LabeledContent("Commands", value: Launchers.commands(of: kind, line: line).formatted())
      } header: {
        Text("Terminal")
      } footer: {
        Text(
          (note.map { "\($0) " } ?? "")
            + localized(
              """
              A site of the type App with its own server starts with one of these, \
              and \(appName) gives it an address and HTTPS.
              """))
      }
      RemoveVersionSection(model: model, kind: kind, version: version)
    }
    .pageToolbar()
  }
}
