<?php
// example_php_composer: a class is loaded through vendor/autoload.php.
// Composer writes that file: run `composer dump-autoload` in this folder (scripts/install-examples does it).
header('Content-Type: text/plain; charset=utf-8');
$autoload = dirname(__DIR__) . '/vendor/autoload.php';
if (!is_file($autoload)) {
    http_response_code(503);
    echo "example_php_composer: vendor/ is missing. Run composer dump-autoload in this folder.\n";
    exit;
}
$loader = require $autoload;
echo "example_php_composer: ok\n";
echo 'PHP ', PHP_VERSION, ', loaded through ', $loader::class, "\n";
echo (new Example\Greeting())->text(), "\n";
