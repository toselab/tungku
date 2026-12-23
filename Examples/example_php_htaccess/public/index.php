<?php
// example_php_htaccess: every address that is not a file goes to this page (.htaccess).
// The site also has a second name, example-other-name.local.
header('Content-Type: text/plain; charset=utf-8');
echo "example_php_htaccess: ok\n";
echo 'Asked for: ', parse_url($_SERVER['REQUEST_URI'], PHP_URL_PATH), "\n";
echo 'Under the name: ', $_SERVER['HTTP_HOST'], "\n";
