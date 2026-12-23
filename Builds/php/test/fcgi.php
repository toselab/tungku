<?php
[, $host, $port, $script] = $argv;
$record = function (int $type, string $body) {
    return pack('CCnnCx', 1, $type, 1, strlen($body), 0) . $body;
};
$params = '';
$request = [
    'GATEWAY_INTERFACE' => 'CGI/1.1',
    'SERVER_PROTOCOL' => 'HTTP/1.1',
    'SERVER_NAME' => 'localhost',
    'REMOTE_ADDR' => '127.0.0.1',
    'REQUEST_METHOD' => 'GET',
    'REQUEST_URI' => '/' . basename($script),
    'SCRIPT_NAME' => '/' . basename($script),
    'SCRIPT_FILENAME' => $script,
];
foreach ($request as $name => $value) {
    $params .= pack('NN', strlen($name) | 0x80000000, strlen($value) | 0x80000000) . $name . $value;
}
$socket = @fsockopen($host, (int) $port, $code, $message, 2) ?: exit(1);
fwrite($socket, $record(1, pack('nCx5', 1, 0)) . $record(4, $params) . $record(4, '') . $record(5, ''));
$answer = '';
while (strlen($head = (string) stream_get_contents($socket, 8)) === 8) {
    $head = unpack('Cversion/Ctype/nid/nlength/Cpadding', $head);
    $body = (string) stream_get_contents($socket, $head['length'] + $head['padding']);
    if ($head['type'] === 6) {
        $answer .= substr($body, 0, $head['length']);
    } elseif ($head['type'] === 7) {
        fwrite(STDERR, substr($body, 0, $head['length']));
    }
    if ($head['type'] === 3) {
        break;
    }
}
echo $answer;
exit(strpos($answer, "\r\n\r\n") !== false ? 0 : 1);
