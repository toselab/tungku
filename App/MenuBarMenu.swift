import Core
import SwiftUI

// note: the top of the menu holds a line only while it is true and can be acted on; a site
// that is not running carries its state in words too, since a menu shows no colour.
// The groups are sections, so one line is drawn between two of them whichever are there.
struct MenuBarMenu: View {
  let model: AppModel
  @Environment(\.openWindow) private var openWindow
  @Environment(\.openSettings) private var openSettings

  var body: some View {
    let sites = model.byNeed(model.sites, asked: model.lastAsked)
    let recent = Array(sites.filter { $0.1.level != .stopped }.prefix(5))
    Text(model.runningSummary)
    if !model.faults.isEmpty { Section("Needs Attention") { rows(of: model.faults) } }
    let open = model.openToOthers
    if !open.isEmpty {
      Section("Open to Others") {
        ForEach(open) { site in
          let link = model.publicLinks[site.name]
          Menu("\(site.label): \(Self.words(isShared: site.isShared, hasLink: link != nil))") {
            if let address = link?.address {
              Button("Copy Link") {
                copyText(address.absoluteString)
              }
            }
            if link != nil {
              Button("Close Link") { Task { await model.closePublicLink(for: site.name) } }
            }
            if site.isShared {
              Button("Stop Sharing") {
                Task { await model.change(site.name) { $0.shared = nil } }
              }
            }
          }
        }
      }
    }
    if !model.advices.isEmpty { Section("Worth a Look") { rows(of: model.advices) } }
    if !sites.isEmpty {
      Section {
        ForEach(recent, id: \.0.id) { site, status in
          row(site, status, title: status.word.map { "\(site.address): \($0)" } ?? site.address)
        }
        if sites.count > recent.count {
          Menu("All Sites") {
            ForEach(SiteStatus.Level.byNeed, id: \.self) { level in
              let found = sites.filter { $0.1.level == level }
              if !found.isEmpty {
                Section(level.title) {
                  ForEach(found, id: \.0.id) { site, status in
                    row(site, status, title: site.address)
                  }
                }
              }
            }
          }
        }
      }
    }
    Section { servicesAndTools }
    Section {
      if model.running.isEmpty {
        Button("Start All") { Task { await model.startAll() } }
      } else {
        Button("Stop All") { Task { await model.stopAll() } }
      }
    }
    Section {
      Button("Open \(appName)") { show(model.selection ?? .home) }
      Button("Settings…") {
        openSettings()
        NSApp.activate()
      }
      Button("Quit and Stop Everything") {
        NSApp.terminate(nil)
      }
    }
  }

  @ViewBuilder private var servicesAndTools: some View {
    Menu("Services") {
      ForEach(model.services) { service in
        Toggle(
          service.needsAttention ? "\(service.title): \(service.status)" : service.title,
          isOn: Binding(
            get: { service.isRunning }, set: { _ in Task { await service.toggle() } })
        )
        .disabled(service.isChanging)
      }
    }
    Menu("Tools") {
      ForEach(model.toolRows.filter(\.isInstalled)) { row in
        Button(row.kind.name) {
          Task {
            let address =
              if let service = row.service {
                await model.page(of: service)
              } else if row.kind == .phpMyAdmin {
                await model.phpMyAdminLink()
              } else {
                await model.address(ofTool: row.kind)
              }
            if let address { OpenIn.browse(address) } else { show(row.selection) }
          }
        }
      }
      Button("Logs") { show(.logs) }
    }
  }

  private func rows(of troubles: [Trouble]) -> some View {
    ForEach(troubles) { trouble in
      Button("\(trouble.title): \(trouble.text)") {
        if let shown = trouble.shown { show(shown) } else { showCheckSetup() }
      }
    }
  }

  static func words(isShared: Bool, hasLink: Bool) -> String {
    [
      isShared ? localized("shared on the local network") : nil,
      hasLink ? localized("public link") : nil,
    ]
    .compactMap { $0 }.joined(separator: ", ")
  }

  private func row(_ site: Site, _ status: SiteStatus, title: String) -> some View {
    Button(title, systemImage: status.symbol) {
      if status.level == .attention {
        show(.site(site.name))
      } else {
        Task { await model.open(site) }
      }
    }
    .labelStyle(.titleAndIcon)
  }

  private func show(_ selection: Selection) {
    model.selection = selection
    openWindow(id: "main")
    NSApp.activate()
  }

  private func showCheckSetup() {
    model.settingsTab = .checkSetup
    openSettings()
    NSApp.activate()
  }
}

// note: a notification's click has no way of its own to open the window, so the app's menu,
// which is built when the app opens, hands the model the action; it adds no menu item.
struct WindowOpener: View {
  let model: AppModel
  @Environment(\.openWindow) private var openWindow

  var body: some View { handed() }

  private func handed() -> EmptyView {
    model.showWindow = {
      openWindow(id: "main")
      NSApp.activate()
    }
    return EmptyView()
  }
}
