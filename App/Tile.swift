import Core
import SwiftUI

extension ServiceKind {
  var symbol: String {
    switch id {
    case "mailpit": "envelope"
    case "phpmyadmin": "tablecells.badge.ellipsis"
    case "memcached": "memorychip"
    case "meilisearch", "typesense": "magnifyingglass"
    case "mongodb": "leaf"
    case "rustfs": "externaldrive"
    case "phpcacheadmin": "bolt.badge.clock"
    default:
      switch category {
      case .cache: "bolt"
      case .database, .store: "cylinder"
      case .webServer: "globe"
      case .language: "chevron.left.forwardslash.chevron.right"
      case .tool: "tablecells"
      }
    }
  }

  var tint: Color {
    switch category {
    case .cache: .orange
    case .database: .blue
    case .store: .green
    case .webServer: .purple
    case .language: .indigo
    case .tool: .teal
    }
  }

  var summary: String {
    switch id {
    case "adminer": localized("MySQL, MariaDB, PostgreSQL and SQLite databases in the browser")
    case "phpmyadmin": localized("MySQL and MariaDB databases in the browser")
    case "mailpit": localized("Catches every message your sites send; nothing leaves this Mac")
    case "phpcacheadmin": localized("Valkey, Redis and Memcached contents in the browser")
    case "meilisearch": localized("Search server for the sites on this Mac")
    case "typesense": localized("Search server for the sites on this Mac")
    case "mongodb": localized("Document database for the sites on this Mac")
    case "rustfs": localized("File storage that speaks S3, for the sites on this Mac")
    case "pgweb": localized("PostgreSQL databases in the browser")
    case "php": localized("Runs the sites that choose this version, and php in Terminal")
    case "composer": localized("Package manager for PHP projects")
    case "node": localized("For front-end builds in a site's folder")
    case "go": localized("The Go language, for apps that run their own server")
    case "rust": localized("The Rust language with cargo, for apps that run their own server")
    case "bun": localized("JavaScript runtime and package manager")
    case "deno": localized("JavaScript and TypeScript runtime")
    case "pnpm": localized("Package manager for Node.js projects")
    case "uv": localized("Python package and project manager")
    case "laravel": localized("Makes Laravel projects in PHP, Go and Rust")
    case "java": localized("The Java development kit, as Eclipse Temurin")
    case "dotnet": localized("The .NET development kit")
    case "python": localized("The Python language with pip, for apps that run their own server")
    case "ruby":
      localized("The Ruby language with gem and bundle, for apps that run their own server")
    case "erlang": localized("The Erlang language and its runtime; Elixir runs on it")
    case "elixir": localized("The Elixir language with mix, for apps that run their own server")
    case "nginx":
      localized("Web server for the sites that choose it; Apache passes their requests on")
    default:
      switch category {
      case .webServer: localized("Web server that answers for every site, over HTTPS")
      case .database: localized("Database server for the sites on this Mac")
      default: localized("In-memory store for caches and sessions")
      }
    }
  }
}

extension ServiceKind {
  var origin: String? {
    switch id {
    case "rust": localized("Its maker's files without the documentation and rust-analyzer.")
    case "mysql":
      localized("Oracle's own files without the parts a local server does not use.")
    case "redis":
      localized(
        """
        Built from its maker's unpatched source. This app is not endorsed, supported or \
        certified by Redis.
        """)
    default: nil
    }
  }

  var group: String {
    if ["composer", "pnpm", "uv", "laravel"].contains(id) { return localized("Project Tools") }
    return switch category {
    case .webServer: localized("Web Servers")
    case .database: localized("Databases")
    case .cache: localized("Caches")
    case .store: localized("Stores")
    case .language: localized("Languages")
    case .tool: localized("Tools")
    }
  }

  static func grouped<Item>(_ items: [Item], by kind: (Item) -> ServiceKind)
    -> [(title: String, items: [Item])]
  {
    var seen: Set<String> = []
    return items.map { kind($0).group }.filter { seen.insert($0).inserted }.map { title in
      (title, items.filter { kind($0).group == title })
    }
  }
}

struct Tile: View {
  private static var images: [String: Image] = [:]

  let mark: String
  let symbol: String
  var tint = Color.gray
  var side: CGFloat?
  @Environment(\.sidebarRowSize) private var rowSize

  init(mark: String, symbol: String, tint: Color = .gray, side: CGFloat? = nil) {
    (self.mark, self.symbol, self.tint, self.side) = (mark, symbol, tint, side)
  }

  init(_ kind: ServiceKind, side: CGFloat? = nil) {
    self.init(mark: kind.id, symbol: kind.symbol, tint: kind.tint, side: side)
  }

  var image: Image {
    if let made = Self.images[mark + symbol] { return made }
    let renderer = ImageRenderer(content: Tile(mark: mark, symbol: symbol, tint: tint, side: 16))
    renderer.scale = 2
    let made = renderer.nsImage.map(Image.init(nsImage:)) ?? Image(systemName: symbol)
    Self.images[mark + symbol] = made
    return made
  }

  var body: some View {
    let side = side ?? (rowSize == .small ? 18 : rowSize == .medium ? 22 : 26)
    let hasMark = NSImage(named: "mark-\(mark)") != nil
    let shape = RoundedRectangle(cornerRadius: side * 0.26, style: .continuous)
    let hasColour = NSColor(named: "tint-\(mark)") != nil
    shape.fill((hasColour ? Color("tint-\(mark)") : tint).gradient)
      .overlay {
        if hasMark {
          Image("mark-\(mark)").resizable().scaledToFit().padding(side * 0.19)
        } else {
          Image(systemName: symbol).symbolVariant(.fill)
            .font(.system(size: side * 0.52, weight: .medium))
        }
      }
      .foregroundStyle(.white)
      .overlay { shape.strokeBorder(.primary.opacity(0.15), lineWidth: 0.5) }
      .frame(width: side, height: side)
      .accessibilityHidden(true)
  }
}

extension AppModel {
  func tile(of site: Site) -> Tile {
    Tile(mark: siteMarks[site.name] ?? "", symbol: "globe", tint: .blue)
  }

  func tile(of log: LogSource) -> Tile {
    if let site = sites.first(where: { log.file.path.hasPrefix($0.folder.path + "/") }) {
      return tile(of: site)
    }
    let name = log.title.prefix { $0 != "-" && $0 != "." }
    let kinds =
      ServiceKind.all + ServiceKind.tools + [.apache, .nginx, .php] + Self.webTools
    return kinds.first { $0.id == name || ($0 == .apache && name == "apache") }.map { Tile($0) }
      ?? Tile(mark: "", symbol: "text.alignleft")
  }

  func otherDevicesAddress(of site: Site) -> String {
    let port = webService?.port ?? 80
    return "http://\(site.address)\(port == 80 ? "" : ":\(port)")"
  }

  var certificateAddress: String? {
    sites.first { $0.isShared && status(of: $0).level == .running }
      .map { otherDevicesAddress(of: $0) + WebServer.deviceCertificatePath }
  }

  var deviceTrustSteps: String {
    localized(
      """
      Once for each device, and then every shared site opens there without a warning, also \
      the sites you share later.
      1. Send the certificate to the device (AirDrop works) and accept it there, or point the \
      device's camera at the code, which is shown while a shared site runs.
      2. Install it in the device's settings. The device asks you to confirm and may ask for \
      its passcode.
      3. Some devices also want the certificate switched on for websites in another part of \
      their settings. Until then their browsers keep warning.
      4. Load the page again.
      On the way the device shows security warnings, as it does for every certificate added by \
      hand; their words differ from device to device. This one vouches for .local addresses \
      only, and its private key never leaves this Mac.
      """)
  }

  func sharingNote(for site: Site) -> String {
    guard site.isShared else { return localized("Only this Mac opens this site.") }
    guard LocalNetwork.address() != nil, let secure = address(of: site) else {
      return localized("This Mac is not on a network.")
    }
    return localized(
      """
      Other devices on the same network open \(secure.absoluteString). A device \
      without \(appName)'s certificate warns first: visit the site anyway, or open \
      \(otherDevicesAddress(of: site)), which has no warning. Send the certificate once \
      from Settings, Network, and every shared site opens there without a warning.
      """)
  }
}

struct TileLabel: View {
  let title: String
  let tile: Tile

  var body: some View {
    HStack(spacing: 10) {
      tile
      Text(title)
    }
  }
}

// note: one centred column; from 1500 points (a window wider than a 16-inch
// MacBook's screen allows) the second group of sections moves into a column of its own.
struct Page<Leading: View, Trailing: View>: View {
  let title: String
  let summary: String
  var status: String?
  var service: ServiceModel?
  var siteStatus: SiteStatus?
  let tile: Tile
  @ViewBuilder let leading: Leading
  @ViewBuilder let trailing: Trailing

  private var header: some View {
    Section {
      VStack(spacing: 6) {
        Tile(mark: tile.mark, symbol: tile.symbol, tint: tile.tint, side: 48)
        Text(title).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
        Text(summary).foregroundStyle(.secondary).multilineTextAlignment(.center)
        if let status {
          HStack(spacing: 5) {
            if let service { StateMark(service: service) }
            if let siteStatus { SiteMark(status: siteStatus) }
            Text(status)
          }
          .font(.callout)
        }
      }
      .frame(maxWidth: .infinity)
      .padding(.vertical, 6)
    }
  }

  var body: some View {
    GeometryReader { space in
      if space.size.width >= 1500 {
        HStack(alignment: .top, spacing: 0) {
          Form {
            header
            leading
          }
          Form { trailing }
        }
        .formStyle(.grouped)
        .frame(maxWidth: 1520)
        .frame(maxWidth: .infinity)
      } else {
        Form {
          header
          leading
          trailing
        }
        .formStyle(.grouped)
      }
    }
    .navigationTitle(title)
    .toolbar(removing: .title)
  }
}

extension View {
  func pageToolbar(@ViewBuilder actions: () -> some View = { EmptyView() }) -> some View {
    toolbar {
      ToolbarSpacer(.flexible)
      ToolbarItemGroup { actions().labelStyle(.titleAndIcon) }
      ToolbarItem {
        SettingsLink {
          Label("Settings", systemImage: "gearshape")
        }
        .help("Open Settings")
      }
    }
  }
}
