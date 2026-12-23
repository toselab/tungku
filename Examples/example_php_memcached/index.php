<?php
// example_php_memcached: PHP stores and reads one value in Memcached, through the memcached
// extension when this PHP has it switched on, else in Memcached's text protocol over a socket.
header('Content-Type: text/plain; charset=utf-8');
$value = 'stored at ' . date('H:i:s');
$version = null;
if (extension_loaded('memcached')) {
    $client = new Memcached();
    $client->addServer('127.0.0.1', 11211);
    $stored = $client->set('example_greeting', $value, 60) ? 'STORED' : '';
    $read = (string) $client->get('example_greeting');
    $answer = $client->getVersion();
    $version = $stored && $answer ? 'VERSION ' . current($answer) : null;
    $message = $client->getResultMessage();
    $through = 'the memcached extension ' . phpversion('memcached');
} elseif ($server = @fsockopen('127.0.0.1', 11211, $code, $message, 2)) {
    fwrite($server, "set example_greeting 0 60 " . strlen($value) . "\r\n$value\r\n");
    $stored = trim(fgets($server));
    fwrite($server, "get example_greeting\r\n");
    fgets($server);
    $read = trim(fgets($server));
    fwrite($server, "version\r\n");
    fgets($server);
    $version = trim(fgets($server));
    fclose($server);
    $through = 'a socket (this PHP has no memcached extension switched on)';
}
if ($version === null) {
    http_response_code(503);
    echo "example_php_memcached: no answer from Memcached 1.6 on port 11211. Start it in Tungku, then reload.\n";
    echo $message, "\n";
    exit;
}
echo $stored === 'STORED' && $read === $value ? "example_php_memcached: ok\n" : "example_php_memcached: unexpected answer\n";
echo 'PHP ', PHP_VERSION, ', server ', $version, "\n";
echo 'Through ', $through, "\n";
echo 'Read back: ', $read, "\n";
