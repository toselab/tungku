<?php
// example_php_sqlite: PHP keeps a counter in an SQLite file. No server is needed.
// The file is in data/, beside the web root, so the browser cannot fetch it.
header('Content-Type: text/plain; charset=utf-8');
$db = new PDO('sqlite:' . dirname(__DIR__) . '/data/visits.sqlite', null, null, [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION]);
$db->exec('CREATE TABLE IF NOT EXISTS visits (at TEXT)');
$db->exec("INSERT INTO visits VALUES (datetime('now'))");
echo "example_php_sqlite: ok\n";
echo 'PHP ', PHP_VERSION, ', SQLite ', $db->getAttribute(PDO::ATTR_SERVER_VERSION), "\n";
echo 'Visits so far: ', $db->query('SELECT COUNT(*) FROM visits')->fetchColumn(), "\n";
