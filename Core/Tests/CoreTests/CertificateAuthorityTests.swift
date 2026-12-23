import Foundation
import Testing

@testable import Core

@Suite struct CertificateAuthorityTests {
  let folder = FileManager.default.temporaryDirectory
    .appending(path: "core tests \(UUID().uuidString)/certs")

  @Test func issuesSiteCertificatesThatOnlyCoverLocalNames() throws {
    defer { try? FileManager.default.removeItem(at: folder.deletingLastPathComponent()) }
    let authority = CertificateAuthority(folder: folder)
    try authority.create(named: "Core Tests Local Authority")
    let made = try Data(contentsOf: authority.certificate)
    try authority.create(named: "Another Name")
    #expect(try Data(contentsOf: authority.certificate) == made)

    let site = try authority.issue(for: ["shop.local", "*.shop.local"])
    #expect(authority.accepts(site, for: "shop.local"))
    #expect(!authority.isTrusted)
    #expect(try authority.hash().count == 64)
    #expect(authority.accepts(site, for: "api.shop.local"))
    #expect(!authority.accepts(site, for: "other.local"))
    #expect(!authority.accepts(site, for: "a.b.shop.local"))

    let permissions = try FileManager.default.attributesOfItem(atPath: site.key.path)
    #expect(permissions[.posixPermissions] as? Int == 0o600)

    let issued = try Data(contentsOf: site.certificate)
    #expect(try authority.issue(for: ["shop.local", "*.shop.local"]) == site)
    #expect(try Data(contentsOf: site.certificate) == issued)
    _ = try authority.issue(for: ["shop.local", "*.shop.local", "admin.shop.local"])
    #expect(try Data(contentsOf: site.certificate) != issued)

    let outside = try authority.issue(for: ["example.com"])
    #expect(!authority.accepts(outside, for: "example.com"))

    let forDevices = try authority.certificateForDevices(named: "Tests Authority")
    #expect(forDevices.lastPathComponent == "Tests Authority.cer")
    let read = try Tool.run(
      "/usr/bin/openssl",
      ["x509", "-inform", "der", "-in", forDevices.path, "-noout", "-text"])
    #expect(read.contains("Core Tests Local Authority") && read.contains("DNS:.local"))
  }
}
