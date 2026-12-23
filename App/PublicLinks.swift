import Core
import Foundation

struct PublicLinkState {
  let process: ServiceProcess
  var address: URL?
  var failure: String?
}

extension AppModel {
  func hasPublicLink(_ site: Site) -> Bool {
    publicLinks[site.name].map { $0.failure == nil } ?? false
  }

  // note: the link is never opened by the app itself and never restored: it ends when it is
  // switched off, when the site stops, at Stop All and so at quit, and a tunnel left by a
  // crash is ended at the next open.
  func openPublicLink(for site: Site) async {
    await closePublicLink(for: site.name)
    guard let program = tunnelProgram, let authority = web?.authority.certificate else { return }
    if status(of: site).level != .running { await start(site) }
    let command = PublicLink.command(
      program, for: site, httpsPort: httpsPort, authority: authority, in: locations)
    try? FileManager.default.removeItem(at: command.log)
    let process = ServiceProcess(command)
    publicLinks[site.name] = PublicLinkState(process: process)
    let fail = { (words: String) in
      guard self.publicLinks[site.name]?.process === process else { return }
      self.publicLinks[site.name]?.failure = words
      self.publicLinks[site.name]?.address = nil
      await process.stop()
    }
    do {
      try await process.start()
    } catch {
      return await fail(error.localizedDescription)
    }
    for _ in 0..<300 where publicLinks[site.name]?.process === process {
      let written = (try? String(contentsOf: command.log, encoding: .utf8)) ?? ""
      if let address = PublicLink.address(in: written) {
        publicLinks[site.name]?.address = address
        Task { [weak self] in
          for await state in process.states {
            if case .exited = state { await self?.publicLinkEnded(site.name, process) }
          }
        }
        return
      }
      if await !process.state.isUp {
        let last = written.split(separator: "\n").last.map(String.init)
        return await fail(last ?? localized("cloudflared stopped at once."))
      }
      try? await Task.sleep(for: .milliseconds(100))
    }
    await fail(
      localized("No address came in 30 seconds. See \(command.log.lastPathComponent) in Logs."))
  }

  private func publicLinkEnded(_ name: String, _ process: ServiceProcess) {
    guard publicLinks[name]?.process === process else { return }
    publicLinks[name]?.address = nil
    publicLinks[name]?.failure = localized(
      "The public link ended by itself. Switch it on for a new one.")
    if let site = sites.first(where: { $0.name == name }) { Self.tells?(.linkEnded(site)) }
  }

  func closePublicLink(for name: String) async {
    if let link = publicLinks.removeValue(forKey: name) { await link.process.stop() }
  }

  func closePublicLinks() async {
    for name in publicLinks.keys { await closePublicLink(for: name) }
  }
}
