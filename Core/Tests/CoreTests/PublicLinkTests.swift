import Foundation
import Testing

@testable import Core

@Suite struct PublicLinkTests {
  @Test func theTunnelIsAskedForOneSiteAndItsAddressIsReadFromWhatItPrints() throws {
    let root = FileManager.default.temporaryDirectory.appending(path: "c t \(UUID())")
    defer { try? FileManager.default.removeItem(at: root) }
    #expect(PublicLink.program(in: [root.path]) == nil)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let program = root.appending(path: "cloudflared")
    try Data("#!/bin/sh\n".utf8).write(to: program)
    #expect(PublicLink.program(in: [root.path]) == nil)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
    #expect(PublicLink.program(in: ["/nowhere", root.path])?.path == program.path)

    let locations = Locations(root: root)
    let site = Site(name: "shop", folder: root)
    let command = PublicLink.command(
      program, for: site, httpsPort: 16443, authority: root.appending(path: "authority.pem"),
      in: locations)
    #expect(
      command.arguments == [
        "tunnel", "--no-autoupdate", "--url", "https://127.0.0.1:16443", "--http-host-header",
        "shop.local", "--origin-server-name", "shop.local", "--origin-ca-pool",
        root.appending(path: "authority.pem").path,
      ])
    #expect(command.environment["HOME"]?.hasPrefix(root.path) == true)
    #expect(command.pidFile?.lastPathComponent == "public-link-shop.pid" && command.port == nil)
    #expect(command.log.lastPathComponent == "public-link-shop.log")

    let printed = """
      2026-12-18T00:00:00Z INF Requesting new quick Tunnel on trycloudflare.com...
      2026-12-18T00:00:01Z INF |  https://calm-river-words.trycloudflare.com          |
      """
    #expect(
      PublicLink.address(in: printed)?.absoluteString
        == "https://calm-river-words.trycloudflare.com")
    #expect(PublicLink.address(in: "Requesting new quick Tunnel on trycloudflare.com...") == nil)
  }
}
