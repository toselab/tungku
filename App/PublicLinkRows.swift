import Core
import SwiftUI

struct PublicLinkRows: View {
  let model: AppModel
  let site: Site
  @State private var isChanging = false

  var body: some View {
    let link = model.publicLinks[site.name]
    if model.tunnelProgram == nil {
      LabeledContent {
        Text("cloudflared is not installed")
      } label: {
        Text("Public link")
        Text(
          """
          An address on the internet for this site, through a quick tunnel of Cloudflare. \
          \(appName) does not install cloudflared; with Homebrew: brew install cloudflared, \
          then reopen \(appName).
          """)
      }
    } else {
      Toggle(
        isOn: Binding(
          get: { model.hasPublicLink(site) },
          set: { on in
            isChanging = true
            Task {
              if on {
                await model.openPublicLink(for: site)
              } else {
                await model.closePublicLink(for: site.name)
              }
              isChanging = false
            }
          })
      ) {
        Text("Public link")
        Text(
          """
          Gives this site an address on the internet through a quick tunnel of Cloudflare. \
          Anyone who has the address reaches the site until you switch this off, stop \
          the site or quit \(appName).
          """)
      }
      .disabled(isChanging)
      if let failure = link?.failure {
        Label(failure, systemImage: "exclamationmark.triangle")
      } else if let address = link?.address {
        LabeledContent {
          VStack(alignment: .trailing) {
            HStack {
              Link(address.absoluteString, destination: address)
              Button("Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(address.absoluteString, forType: .string)
              }
              .help("Copy the public address")
            }
            QRCode(text: address.absoluteString)
          }
        } label: {
          Text("Public address")
          Text(
            """
            New each time the link is switched on. A page that writes the site's own address \
            still points at \(site.address).
            """)
        }
      } else if link != nil {
        LabeledContent("Public address") { ProgressView().controlSize(.small) }
      }
    }
  }
}
