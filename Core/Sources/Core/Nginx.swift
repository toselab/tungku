import Foundation

// note: nginx never faces the browser. Apache holds ports 80 and 443 and the certificates, and
// passes an nginx site's requests on to this one port on this Mac; nginx learns the
// caller and the scheme from the headers Apache sets.
enum Nginx {
  static func quoted(_ text: String) -> String {
    "\"\(text.replacing("\\", with: "\\\\").replacing("\"", with: "\\\""))\""
  }

  static func value(_ text: String) -> String {
    quoted(text).replacing("$", with: "${dollar}")
  }

  static func command(
    _ program: InstalledProgram, port: Int, locations: Locations
  ) -> ServiceCommand {
    let instance = locations.service("nginx")
    var command = ServiceCommand(
      executable: program.directory.appending(path: "sbin/nginx"),
      arguments: arguments(config: instance.appending(path: "nginx.conf"), locations: locations),
      workingDirectory: instance,
      log: locations.logs.appending(path: "nginx-error.log"),
      port: port,
      pidFile: ServiceKind.nginx.pidFile(of: program, in: locations))
    command.revivesAfter = .seconds(5)
    return command
  }

  static func arguments(config: URL, locations: Locations) -> [String] {
    [
      "-p", locations.service("nginx").path + "/", "-c", config.path,
      "-e", locations.logs.appending(path: "nginx-error.log").path,
    ]
  }

  static let parameters = [
    "QUERY_STRING $query_string", "REQUEST_METHOD $request_method",
    "CONTENT_TYPE $content_type", "CONTENT_LENGTH $content_length",
    "SCRIPT_NAME $fastcgi_script_name", "REQUEST_URI $request_uri",
    "DOCUMENT_URI $document_uri", "DOCUMENT_ROOT $document_root",
    "SCRIPT_FILENAME $document_root$fastcgi_script_name",
    "SERVER_PROTOCOL $server_protocol", "REQUEST_SCHEME $site_scheme",
    "HTTPS $site_https if_not_empty", "GATEWAY_INTERFACE CGI/1.1", "SERVER_SOFTWARE nginx",
    "REMOTE_ADDR $remote_addr", "REMOTE_PORT $remote_port", "SERVER_ADDR $server_addr",
    "SERVER_PORT $site_port", "SERVER_NAME $host", "REDIRECT_STATUS 200",
  ]

  static func config(
    sites: [Site], program: URL, instance: URL, logs: URL, port: Int, httpPort: Int,
    httpsPort: Int, phpPorts: [String: Int], uploadMegabytes: Int
  ) -> String {
    let temporary = { (name: String) in quoted(instance.appending(path: "tmp/\(name)").path) }
    var lines = [
      "daemon off;",
      "worker_processes 2;",
      "pid \(quoted(instance.appending(path: "nginx-own.pid").path));",
      "error_log \(quoted(logs.appending(path: "nginx-error.log").path));",
      "events {",
      "  worker_connections 256;",
      "}",
      "http {",
      "  geo $dollar {",
      "    default \"$\";",
      "  }",
      "  include \(quoted(program.appending(path: "conf/mime.types").path));",
      "  default_type application/octet-stream;",
      "  types {", "    application/manifest+json webmanifest;", "  }",
      "  gzip on;",
      "  gzip_types \(Apache.compressed.dropFirst().joined(separator: " "));",
      "  log_format site '$host $remote_addr - $remote_user [$time_local] \"$request\" "
        + "$status $body_bytes_sent';",
      "  access_log \(quoted(logs.appending(path: "nginx-access.log").path)) site;",
      "  client_body_temp_path \(temporary("body"));",
      "  fastcgi_temp_path \(temporary("fastcgi"));",
      "  proxy_temp_path \(temporary("proxy"));",
      "  uwsgi_temp_path \(temporary("uwsgi"));",
      "  scgi_temp_path \(temporary("scgi"));",
      "  client_max_body_size \(uploadMegabytes)m;",
      "  server_tokens off;",
      "  absolute_redirect off;",
      "  set_real_ip_from 127.0.0.1;",
      "  real_ip_header X-Forwarded-For;",
      "  map $http_x_forwarded_proto $site_https {",
      "    default \"\";",
      "    https on;",
      "  }",
      "  map $http_x_forwarded_proto $site_scheme {",
      "    default http;",
      "    https https;",
      "  }",
      "  map $http_x_forwarded_proto $site_port {",
      "    default \(httpPort);",
      "    https \(httpsPort);",
      "  }",
      "  server {",
      "    listen 127.0.0.1:\(port) default_server;",
      "    return 404;",
      "  }",
    ]
    for site in sites where site.usesNginx {
      lines += [
        "  server {",
        "    listen 127.0.0.1:\(port);",
        "    server_name \(site.names.joined(separator: " "));",
        "    root \(value(site.documentRoot.path));",
        "    index index.php index.html;",
        "    error_log \(quoted(logs.appending(path: "site-\(site.name)-error.log").path));",
        "    location ~ /\\.(?!well-known(/|$)) {", "      return 403;", "    }",
      ]
      guard let line = site.php, let phpPort = phpPorts[line] else {
        lines += [
          "    location ~ \\.php$ {", "      return 403;", "    }",
          "    location / {", "      try_files $uri $uri/ =404;", "    }", "  }",
        ]
        continue
      }
      lines += (site.rules ?? Site.defaultRules).split(whereSeparator: \.isNewline).map {
        "    \($0)"
      }
      lines += [
        "    location ~ [^/]\\.php(/|$) {",
        "      fastcgi_split_path_info ^(.+?\\.php)(/.*)$;",
        "      set $path_info $fastcgi_path_info;",
        "      try_files $fastcgi_script_name =404;",
        "      fastcgi_param PATH_INFO $path_info if_not_empty;",
      ]
      lines += parameters.map { "      fastcgi_param \($0);" }
      let ownLog = value("error_log=\(PHP.log(of: site, in: logs).path)")
      lines += ["      fastcgi_param PHP_ADMIN_VALUE \(ownLog);"]
      lines += (site.environment ?? [:]).sorted { $0.key < $1.key }.map {
        "      fastcgi_param \($0.key) \(value($0.value));"
      }
      lines += [
        "      fastcgi_pass 127.0.0.1:\(phpPort);", "      fastcgi_read_timeout 300;", "    }",
        "  }",
      ]
    }
    return (lines + ["}"]).joined(separator: "\n") + "\n"
  }
}
