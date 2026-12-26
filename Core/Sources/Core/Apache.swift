import Foundation

enum Apache {
  static let fallbackName = "no-site-here.local"

  static let modules = [
    "mpm_event", "unixd", "authz_core", "authz_host", "dir", "mime", "log_config", "env",
    "setenvif", "alias", "headers", "filter", "deflate", "expires", "rewrite", "autoindex",
    "socache_shmcb", "ssl", "http2", "proxy", "proxy_fcgi", "proxy_http", "access_compat",
    "authn_core", "authn_file", "authz_user", "auth_basic", "slotmem_shm", "proxy_balancer",
    "lbmethod_byrequests",
  ]

  static func quoted(_ text: String) -> String {
    "\"\(text.replacing("\\", with: "\\\\").replacing("\"", with: "\\\""))\""
  }

  static let compressed = [
    "text/html", "text/plain", "text/css", "text/javascript", "text/xml", "application/javascript",
    "application/json", "application/xml", "application/manifest+json", "image/svg+xml",
  ]

  static let localNetwork = [
    "10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "169.254.0.0/16", "fe80::/10", "fc00::/7",
  ]

  // note: a site's .htaccess can replace `Require local`, so each site also refuses other
  // callers before any folder rule is read. A shared site lets in the addresses of a
  // local network and no others. Apache reads `! a && ! b` as `!(a && !b)`, hence the brackets.
  static func callers(shared: Bool) -> [String] {
    let allowed = ["127.0.0.0/8", "::1"] + (shared ? localNetwork : [])
    return [
      "  RewriteEngine On",
      "  RewriteCond expr \"!(\(allowed.map { "-R '\($0)'" }.joined(separator: " || ")))\"",
      "  RewriteCond %{REMOTE_ADDR}#%{SERVER_ADDR} !^([^#]+)#\\1$",
      "  RewriteRule ^ - [F]",
    ]
  }

  static let fromThisMac = [
    "  RewriteCond expr \"-R '127.0.0.0/8' || -R '::1'\" [OR]",
    "  RewriteCond %{REMOTE_ADDR}#%{SERVER_ADDR} ^([^#]+)#\\1$",
  ]

  // note: the public certificate of the authority, for a device to fetch from a shared site
  // that is started; never a key.
  static let authorityPath = "/.well-known/local-authority.crt"

  static func stoppedPage(_ address: String, _ hint: String) -> String {
    Wording.$isPlain.withValue(false) {
      page(localized("\(address) is stopped"), localized("\(hint) This page then opens the site."))
    }
  }

  static func page(withoutPHP line: String, _ address: String) -> String {
    Wording.$isPlain.withValue(false) { page(address, localized("PHP \(line) is not installed.")) }
  }

  private static func page(_ title: String, _ text: String) -> String {
    let page =
      "<!doctype html><meta name=color-scheme content='light dark'>"
      + "<meta http-equiv=refresh content=3><title>\(title)</title>"
      + "<body style='font:15px -apple-system,sans-serif;text-align:center;padding:4em 1em'>"
      + "<h1 style='font-size:22px'>\(title)</h1><p>\(text)</p>"
    return page.unicodeScalars.map { $0.isASCII ? String($0) : "&#\($0.value);" }.joined()
  }

  static func literal(_ path: String) -> String {
    path.replacing(/[\\\[\]*?]/) { $0.output == "\\" ? "[\\\\]" : "[\($0.output)]" }
  }

  static func config(
    sites: [Site], certificates: [String: SiteCertificate], fallback: SiteCertificate,
    instance: URL, logs: URL, httpPort: Int, httpsPort: Int, phpPorts: [String: Int] = [:],
    nginxPort: Int? = nil, uploadMegabytes: Int = 0, stopped: Set<String> = [],
    stoppedHint: String = "", deviceCertificate: URL? = nil, sleeping: Set<String> = [],
    wakePort: Int? = nil, traced: Set<String> = []
  ) -> String {
    let run = quoted(instance.appending(path: "run").path)
    var lines = [
      "ServerName localhost",
      "Listen \(httpPort)",
      "Listen \(httpsPort) https",
      "PidFile \(quoted(instance.appending(path: "httpd-own.pid").path))",
      "DefaultRuntimeDir \(run)",
      "ErrorLog \(quoted(logs.appending(path: "apache-error.log").path))",
    ]
    lines += (modules + (traced.isEmpty ? [] : ["unique_id"])).map {
      "LoadModule \($0)_module modules/mod_\($0).so"
    }
    lines += [
      "TypesConfig conf/mime.types",
      "AddType application/manifest+json .webmanifest",
      "LogFormat \"%v %h %l %u %t \\\"%r\\\" %>s %b %D\" site",
      "CustomLog \(quoted(logs.appending(path: "apache-access.log").path)) site",
      "DirectoryIndex index.php index.html",
      "SSLSessionCache \(quoted("shmcb:\(instance.appending(path: "run/ssl_scache").path)(512000)"))",
      "Protocols h2 http/1.1",
      "ServerTokens Prod",
      "DeflateAlterETag NoChange",
      "ProxyTimeout 300",
      "LimitRequestBody \(uploadMegabytes * 1_048_576)",
      "<If \"req_novary('Content-Length') -gt \(uploadMegabytes * 1_048_576)\">",
      "  Redirect 413 /",
      "</If>",
      "<Directory />",
      "  AllowOverride None",
      "  Require all denied",
      "</Directory>",
      "<VirtualHost *:\(httpPort)>",
      "  ServerName localhost",
      "  Redirect 404 /",
      "</VirtualHost>",
      "<VirtualHost *:\(httpsPort)>",
      "  ServerName \(fallbackName)",
      "  Redirect 404 /",
      "  SSLEngine on",
      "  SSLCertificateFile \(quoted(fallback.certificate.path))",
      "  SSLCertificateKeyFile \(quoted(fallback.key.path))",
      "</VirtualHost>",
    ]
    if let deviceCertificate {
      lines += [
        "<Directory \(quoted(literal(deviceCertificate.deletingLastPathComponent().path)))>",
        "  Require local", "  Require ip \(localNetwork.joined(separator: " "))", "</Directory>",
      ]
    }
    for site in sites {
      let folder = quoted(site.documentRoot.path)
      let isStopped = stopped.contains(site.name)
      let missing = site.proxy == nil ? site.php.flatMap { phpPorts[$0] == nil ? $0 : nil } : nil
      let passedOn =
        isStopped || missing != nil ? nil : site.proxy ?? (site.usesNginx ? nginxPort : nil)
      let own = "balancer://\(site.name)/"
      let ownLogs = ["error", "access"].map {
        quoted(logs.appending(path: "site-\(site.name)-\($0).log").path)
      }
      let whenStarted =
        site.proxy.map {
          [
            "  ProxyPreserveHost On", "  <Proxy \(own)>",
            "    BalancerMember http://127.0.0.1:\($0) upgrade=websocket retry=1",
            "    BalancerMember http://[::1]:\($0) upgrade=websocket retry=1 status=+H",
            "  </Proxy>", "  ProxyPass / \(own)", "  ProxyPassReverse / \(own)",
          ]
        }
        ?? passedOn.map { "http://127.0.0.1:\($0)/" }.map {
          [
            "  ProxyPreserveHost On", "  ProxyPass / \($0) upgrade=websocket",
            "  ProxyPassReverse / \($0)",
          ]
        }
        ?? ["  DocumentRoot \(folder)", "  RedirectMatch 403 \"/\\.(?!well-known(/|$))\""]
        + (site.php == nil
          ? ["  RedirectMatch 403 \"(?i)\\.php$\""] : [])
        + (site.environment ?? [:]).sorted { $0.key < $1.key }.map {
          "  SetEnv \($0.key) \(quoted($0.value))"
        }
      let wakes = isStopped && sleeping.contains(site.name) ? wakePort : nil
      let serve =
        wakes.map { ["  ProxyPreserveHost On", "  ProxyPass / http://127.0.0.1:\($0)/"] }
        ?? (isStopped
        ? stoppedPage(site.address, stoppedHint)
        : missing.map {
          page(withoutPHP: $0, site.address)
        }).map { ["  ErrorDocument 503 \(quoted($0))", "  Redirect 503 /"] } ?? whenStarted
      let offered = site.isShared && !isStopped ? deviceCertificate : nil
      let certificateLines =
        offered.map {
          ["  Alias \(authorityPath) \(quoted($0.path))"]
            + (passedOn == nil ? [] : ["  ProxyPass \(authorityPath) !"])
        } ?? []
      let names = { (scheme: String) in
        ["  ServerName \(site.address)"] + site.extraNames.map { "  ServerAlias \($0)" }
          + ["  ErrorLog \(ownLogs[0])", "  CustomLog \(ownLogs[1]) site"] + certificateLines
          + (traced.contains(site.name) && passedOn == nil && !isStopped
            ? [
              "  RequestHeader set Cookie \"expr=XDEBUG_TRACE=1; %{HTTP_COOKIE}\"",
              "  CustomLog \(quoted(RequestTrace.log(of: site, in: logs).path)) "
                + "\"\(RequestTrace.logFormat)\"",
            ] : [])
          + serve
          + (passedOn == nil && wakes == nil
            ? [] : ["  RequestHeader set X-Forwarded-Proto \(scheme)"])
          + callers(shared: site.isShared)
      }
      let secure = "https://%{SERVER_NAME}\(httpsPort == 443 ? "" : ":\(httpsPort)")%{REQUEST_URI}"
      let toHTTPS = certificates[site.name].map { _ in
        (site.isShared ? fromThisMac : []) + ["  RewriteRule ^ \(secure) [R=307,L,NE]"]
      }
      lines +=
        ["<VirtualHost *:\(httpPort)>"] + names("http") + (toHTTPS ?? []) + ["</VirtualHost>"]
      if let certificate = certificates[site.name] {
        lines +=
          ["<VirtualHost *:\(httpsPort)>"] + names("https") + [
            "  SSLEngine on",
            "  SSLCertificateFile \(quoted(certificate.certificate.path))",
            "  SSLCertificateKeyFile \(quoted(certificate.key.path))",
            "</VirtualHost>",
          ]
      }
      if passedOn != nil { continue }
      lines += [
        "<Directory \(quoted(literal(site.documentRoot.path)))>",
        "  Options FollowSymLinks",
        "  AddOutputFilterByType DEFLATE \(compressed.joined(separator: " "))",
        "  AllowOverride All",
        "  Require local",
      ]
      if site.isShared { lines += ["  Require ip \(localNetwork.joined(separator: " "))"] }
      if let port = site.php.flatMap({ phpPorts[$0] }) {
        lines += [
          "  DirectoryIndex index.php index.html",
          "  CGIPassAuth On",
          "  SetEnv proxy-sendcl 1",
          "  SetEnv PHP_ADMIN_VALUE \(quoted("error_log=\(PHP.log(of: site, in: logs).path)"))",
          "  <FilesMatch \"(?i)\\.php$\">",
          "    <If \"-f %{REQUEST_FILENAME}\">",
          "      SetHandler \"proxy:fcgi://127.0.0.1:\(port)\"",
          "    </If>",
          "  </FilesMatch>",
        ]
      } else {
        lines += ["  DirectoryIndex index.html"]
      }
      lines += ["</Directory>"]
    }
    return lines.joined(separator: "\n") + "\n"
  }
}
