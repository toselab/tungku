import Foundation

public struct SiteCertificate: Equatable, Sendable {
  public let certificate: URL
  public let key: URL
}

public struct CertificateAuthority: Sendable {
  public let folder: URL
  public var certificate: URL { folder.appending(path: "authority.pem") }
  var key: URL { folder.appending(path: "authority.key") }

  public var roots: URL { folder.appending(path: "roots.pem") }

  // note: the roots macOS trusts and this authority's own certificate, as one file for the
  // programs that read a file and not the keychain (PHP, Python, Ruby). Written again when
  // it is a day old or the authority is newer.
  @discardableResult
  public func writeRoots() -> URL? {
    let files = FileManager.default
    let changed = { (file: URL) in
      (try? files.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
    }
    if let written = changed(roots), Date.now.timeIntervalSince(written) < 86400,
      (changed(certificate) ?? .distantPast) <= written
    {
      return roots
    }
    let keychain = "/System/Library/Keychains/SystemRootCertificates.keychain"
    guard
      let system = try? Tool.run("/usr/bin/security", ["find-certificate", "-a", "-p", keychain]),
      system.contains("BEGIN CERTIFICATE")
    else { return files.fileExists(atPath: roots.path) ? roots : nil }
    let own = (try? String(contentsOf: certificate, encoding: .utf8)) ?? ""
    try? files.createDirectory(at: folder, withIntermediateDirectories: true)
    try? (system + own).write(to: roots, atomically: true, encoding: .utf8)
    return files.fileExists(atPath: roots.path) ? roots : nil
  }

  public init(folder: URL) {
    self.folder = folder
  }

  public func create(named name: String) throws {
    guard !FileManager.default.fileExists(atPath: certificate.path) else { return }
    try FileManager.default.createDirectory(
      at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    let settings = folder.appending(path: "authority.cnf")
    try """
    [req]
    distinguished_name = subject
    x509_extensions = authority
    prompt = no
    [subject]
    CN = \(name)
    [authority]
    basicConstraints = critical, CA:TRUE, pathlen:0
    keyUsage = critical, keyCertSign, cRLSign
    nameConstraints = critical, permitted;DNS:.local
    subjectKeyIdentifier = hash
    """.write(to: settings, atomically: true, encoding: .utf8)
    defer { try? FileManager.default.removeItem(at: settings) }
    try makeKey(at: key)
    try Tool.run(
      openssl,
      [
        "req", "-x509", "-new", "-key", key.path, "-sha256", "-days", "3650",
        "-config", settings.path, "-out", certificate.path,
      ])
  }

  public func issue(for names: [String], days: Int = 397) throws -> SiteCertificate {
    let first = try require(names.first)
    let site = SiteCertificate(
      certificate: folder.appending(path: "\(first).pem"),
      key: folder.appending(path: "\(first).key"))
    if covers(site, names) { return site }
    let request = folder.appending(path: "\(first).csr")
    let settings = folder.appending(path: "\(first).cnf")
    try """
    [site]
    basicConstraints = critical, CA:FALSE
    keyUsage = critical, digitalSignature
    extendedKeyUsage = serverAuth
    authorityKeyIdentifier = keyid
    subjectAltName = \(names.map { "DNS:\($0)" }.joined(separator: ", "))
    """.write(to: settings, atomically: true, encoding: .utf8)
    defer { for file in [request, settings] { try? FileManager.default.removeItem(at: file) } }
    try makeKey(at: site.key)
    try Tool.run(
      openssl,
      ["req", "-new", "-key", site.key.path, "-subj", "/CN=\(first)", "-out", request.path])
    try Tool.run(
      openssl,
      [
        "x509", "-req", "-in", request.path, "-CA", certificate.path, "-CAkey", key.path,
        "-CAserial", folder.appending(path: "authority.srl").path, "-CAcreateserial", "-sha256",
        "-days", "\(days)", "-extfile", settings.path,
        "-extensions", "site", "-out", site.certificate.path,
      ])
    return site
  }

  public func accepts(_ site: SiteCertificate, for name: String) -> Bool {
    (try? Tool.run(
      "/usr/bin/security",
      [
        "verify-cert", "-c", site.certificate.path, "-r", certificate.path, "-p", "ssl",
        "-n", name, "-L",
      ])) != nil
  }

  public var isTrusted: Bool {
    let name = "no-site-here.local"
    guard FileManager.default.fileExists(atPath: certificate.path),
      let site = try? issue(for: [name])
    else { return false }
    return
      (try? Tool.run(
        "/usr/bin/security",
        ["verify-cert", "-c", site.certificate.path, "-p", "ssl", "-n", name, "-L"])) != nil
  }

  public func trust() throws {
    let keychain = URL.libraryDirectory.appending(path: "Keychains/login.keychain-db").path
    try Tool.run(
      "/usr/bin/security",
      ["add-trusted-cert", "-r", "trustRoot", "-p", "ssl", "-k", keychain, certificate.path])
  }

  // note: other devices install the certificate from a binary .cer file.
  public func certificateForDevices(named name: String) throws -> URL {
    let copy = folder.appending(path: "\(name).cer")
    try Tool.run(
      openssl, ["x509", "-in", certificate.path, "-outform", "der", "-out", copy.path])
    return copy
  }

  // note: ending trust leaves the certificate itself in the login keychain; it is deleted there
  // by its SHA-256, and one that is not found is no failure.
  public func untrust() throws {
    try Tool.run("/usr/bin/security", ["remove-trusted-cert", certificate.path])
    let keychain = URL.libraryDirectory.appending(path: "Keychains/login.keychain-db").path
    _ = try? Tool.run("/usr/bin/security", ["delete-certificate", "-Z", try hash(), keychain])
  }

  func hash() throws -> String {
    try Tool.run(openssl, ["x509", "-in", certificate.path, "-noout", "-fingerprint", "-sha256"])
      .split(separator: "=").last.map { $0.filter(\.isHexDigit) } ?? ""
  }

  private let openssl = "/usr/bin/openssl"

  private func makeKey(at url: URL) throws {
    try Tool.run(
      openssl, ["ecparam", "-genkey", "-name", "prime256v1", "-noout", "-out", url.path])
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
  }

  // note: one that ends within thirty days counts as not issued, so it is made again.
  func isIssued(for names: [String]) -> Bool {
    guard let first = names.first else { return false }
    return covers(
      SiteCertificate(
        certificate: folder.appending(path: "\(first).pem"),
        key: folder.appending(path: "\(first).key")), names)
  }

  private func covers(_ site: SiteCertificate, _ names: [String]) -> Bool {
    guard
      let text = try? Tool.run(
        openssl,
        ["x509", "-in", site.certificate.path, "-noout", "-text", "-checkend", "2592000"]),
      FileManager.default.fileExists(atPath: site.key.path)
    else { return false }
    return names.allSatisfy { text.contains("DNS:\($0)") }
  }
}

private struct NoNames: Error {}

private func require<T>(_ value: T?) throws -> T {
  guard let value else { throw NoNames() }
  return value
}
