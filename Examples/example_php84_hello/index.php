<?php
// example_php84_hello: one PHP page on PHP 8.4.
header('Content-Type: text/plain; charset=utf-8');
echo "example_php84_hello: ok\n";
echo 'PHP ', PHP_VERSION, ' through ', PHP_SAPI, "\n";
echo 'HTTPS: ', ($_SERVER['HTTPS'] ?? 'off'), ', host: ', $_SERVER['HTTP_HOST'], "\n";
