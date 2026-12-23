<?php
// example_php_mail: PHP sends one mail with mail(). Mailpit catches it; nothing leaves this Mac.
header('Content-Type: text/plain; charset=utf-8');
$sent = mail('reader@example.test', 'example_php_mail says hello', 'Sent at ' . date('c') . ' by PHP ' . PHP_VERSION, 'From: example_php_mail@example.test');
if (!$sent) {
    http_response_code(503);
    echo "example_php_mail: the mail was not taken. Start Mailpit in Tungku, then reload.\n";
    exit;
}
echo "example_php_mail: ok\n";
echo "One mail was sent to reader@example.test. Read it at https://mailpit.local\n";
