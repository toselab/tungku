import Foundation

private struct AdminerServer: Encodable {
  var names: [String]
  var driver: String
  var port: String
  var user: String
}

private struct AdminerList: Encodable {
  var adminer: String?
  var servers: [AdminerServer]
}

extension ServiceKind {
  private var adminerDriver: String { self == .postgresql ? "pgsql" : "server" }

  public static func adminerPages(in locations: Locations) -> URL {
    locations.service("adminer").appending(path: "pages")
  }

  // note: the wrapper is the app's, not part of Adminer's archive: it reads the list the app
  // writes, so the two change together.
  public static func writeAdminerServers(
    _ servers: [(kind: ServiceKind, program: InstalledProgram, port: Int)],
    adminer: InstalledProgram?, in locations: Locations
  ) throws {
    let pages = adminerPages(in: locations)
    try FileManager.default.createDirectory(at: pages, withIntermediateDirectories: true)
    let list = servers.compactMap { server in
      server.kind.user.map { user in
        AdminerServer(
          names: [server.kind.instance(server.program), server.kind.id]
            + (server.kind == .postgresql ? ["pgsql"] : []),
          driver: server.kind.adminerDriver, port: "\(server.port)", user: user)
      }
    }
    let known = AdminerList(
      adminer: adminer?.directory.appending(path: "adminer.php").path, servers: list)
    try JSONEncoder().encode(known).write(
      to: locations.service("adminer").appending(path: "servers.json"), options: .atomic)
    let wrapper = Wording.$isPlain.withValue(false) { adminerWrapper }
    try Data(wrapper.utf8).write(to: pages.appending(path: "index.php"), options: .atomic)
    try Data("RewriteEngine On\nRewriteRule !^index\\.php$ index.php [L]\n".utf8).write(
      to: pages.appending(path: ".htaccess"), options: .atomic)
  }

  public func adminerURL(
    at address: String, program: InstalledProgram, database: String? = nil
  ) -> URL? {
    guard category == .database, user != nil else { return nil }
    var link = URLComponents(string: "\(address)/\(instance(program))")
    link?.queryItems = database.map { [URLQueryItem(name: "db", value: $0)] }
    return link?.url
  }

  private static func inPHP(_ text: String) -> String {
    text.replacing("\\", with: "\\\\").replacing("'", with: "\\'")
  }

  private static var adminerWrapper: String {
    #"""
    <?php
    $list = (string) @file_get_contents(dirname(__DIR__) . '/servers.json');
    $known = json_decode($list, true) ?: [];
    $servers = $known['servers'] ?? [];
    $answers = function ($server) {
        $socket = @fsockopen('127.0.0.1', (int) $server['port'], $code, $text, 0.2);
        return $socket && fclose($socket);
    };
    $say = function ($status, $text) {
        http_response_code($status);
        header('Content-Type: text/plain; charset=utf-8');
        exit($text . "\n");
    };
    $go = function ($server, $query = []) {
        foreach (['server', 'pgsql', 'username', 'open', 'port', 'user'] as $old) {
            unset($query[$old]);
        }
        $rest = $query ? '?' . http_build_query($query) : '';
        header('Location: /' . $server['names'][0] . $rest);
        exit;
    };
    if (!is_file($known['adminer'] ?? '')) {
        $say(503, '\#(inPHP(localized("Adminer is not installed.")))');
    }
    $name = trim((string) parse_url($_SERVER['REQUEST_URI'], PHP_URL_PATH), '/');
    if ($name === '') {
        $old = array_values(array_intersect(['pgsql', 'server'], array_keys($_GET)));
        $driver = $_GET['open'] ?? $old[0] ?? null;
        if ($driver === null) {
            foreach ($servers as $server) {
                if ($answers($server)) {
                    $go($server);
                }
            }
            $say(503, '\#(inPHP(localized("No database server is running. Start one, then load this page again.")))');
        }
        $address = is_string($_GET[$driver] ?? null) ? $_GET[$driver] : '';
        $port = (string) (int) ($_GET['port'] ?? substr((string) strrchr($address, ':'), 1));
        foreach ($servers as $server) {
            if ($server['driver'] === $driver && $server['port'] === $port) {
                $go($server, $_GET);
            }
        }
        $say(404, '\#(inPHP(localized("No database server of this app listens on that port.")))');
    }
    $named = array_filter($servers, fn($server) => in_array($name, $server['names'], true));
    if (!$named) {
        $say(404, '\#(inPHP(localized("No database server of this app has that name.")))');
    }
    $target = null;
    foreach ($named as $server) {
        if ($answers($server)) {
            $target = $server;
            break;
        }
    }
    if (!$target) {
        $say(503, '\#(inPHP(localized("That database server is not running. Start it, then load this page again.")))');
    }
    $target['server'] = '127.0.0.1:' . (int) $target['port'];
    unset($_GET['server'], $_GET['pgsql']);
    $_GET = [$target['driver'] => $target['server'], 'username' => $target['user']] + $_GET;
    if (!isset($_GET['file'])) {
        $first = $target['driver'] . '=' . $target['server'];
        $both = $first . '&username=' . $target['user'];
        $forms = [];
        foreach ([$both . '&', $both, $first] as $form) {
            array_push($forms, str_replace('&', '&amp;', $form), $form);
        }
        ob_start(fn($page) => str_replace($forms, '', $page), 65536);
        header_register_callback(function () use ($forms) {
            foreach (headers_list() as $header) {
                if (stripos($header, 'Location:') === 0) {
                    header(str_replace($forms, '', $header));
                }
            }
        });
    }
    function adminer_object()
    {
        class Connected extends Adminer\Adminer
        {
            function login($login, $password)
            {
                return true;
            }
        }
        global $target;
        $_SESSION['pwds'][$target['driver']][$target['server']][$target['user']] = '';
        return new Connected;
    }
    include $known['adminer'];

    """#
  }
}
