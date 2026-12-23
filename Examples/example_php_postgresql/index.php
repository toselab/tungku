<?php
// example_php_postgresql: PHP reads a table from PostgreSQL 19 on this Mac.
// The table comes from database.sql, loaded into the database example_php_postgresql.
$dsn = 'pgsql:host=127.0.0.1;port=5432;dbname=example_php_postgresql';
header('Content-Type: text/plain; charset=utf-8');
try {
    $db = new PDO($dsn, 'postgres', '', [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION, PDO::ATTR_TIMEOUT => 3]);
    echo "example_php_postgresql: ok\n";
    echo 'PHP ', PHP_VERSION, ', server ', $db->getAttribute(PDO::ATTR_SERVER_VERSION), "\n";
    foreach ($db->query('SELECT text FROM greetings ORDER BY id') as $row) {
        echo '- ', $row['text'], "\n";
    }
} catch (PDOException $e) {
    http_response_code(503);
    echo "example_php_postgresql: no answer from PostgreSQL 19 on port 5432. Start it in Tungku, then reload.\n";
    echo $e->getMessage(), "\n";
}
