import Foundation

// note: a quick tunnel of cloudflared, a program the person installs themselves; the app only
// runs it, against one site's HTTPS address on this Mac, and reads the address it prints. It
// gets a folder of its own as HOME, so a tunnel the person has set up for themselves is not
// read or changed.
public enum PublicLink {
  public static func program(in folders: [String] = ["/opt/homebrew/bin", "/usr/local/bin"])
    -> URL?
  {
    folders.map { URL(filePath: $0).appending(path: "cloudflared") }
      .first { FileManager.default.isExecutableFile(atPath: $0.path) }
  }

  public static func command(
    _ program: URL, for site: Site, httpsPort: Int, authority: URL, in locations: Locations
  ) -> ServiceCommand {
    let run = locations.root.appending(path: "run")
    return ServiceCommand(
      executable: program,
      arguments: [
        "tunnel", "--no-autoupdate", "--url", "https://127.0.0.1:\(httpsPort)",
        "--http-host-header", site.address, "--origin-server-name", site.address,
        "--origin-ca-pool", authority.path,
      ],
      environment: ["HOME": run.appending(path: "public-link-home").path],
      log: locations.logs.appending(path: "public-link-\(site.name).log"),
      pidFile: run.appending(path: "public-link-\(site.name).pid"))
  }

  public static func address(in log: String) -> URL? {
    log.firstMatch(of: /https:\/\/[a-z0-9-]+\.trycloudflare\.com/)
      .flatMap { URL(string: String($0.output)) }
  }

  public static func stopLeftovers(of program: URL, in locations: Locations) async {
    let run = locations.root.appending(path: "run")
    for name in (try? FileManager.default.contentsOfDirectory(atPath: run.path)) ?? []
    where name.hasPrefix("public-link-") && name.hasSuffix(".pid") {
      await ServiceProcess(
        ServiceCommand(
          executable: program, log: locations.logs.appending(path: "public-link.log"),
          pidFile: run.appending(path: name))
      ).stopLeftover()
    }
  }
}
