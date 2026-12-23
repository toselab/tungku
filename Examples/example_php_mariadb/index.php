<?php
// example_php_mariadb: PHP reads a table from MariaDB 11.8 on this Mac.
// The table comes from database.sql, loaded into the database example_php_mariadb.
$dsn = 'mysql:host=127.0.0.1;port=3307;dbname=example_php_mariadb';
header('Content-Type: text/plain; charset=utf-8');
try {
    $db = new PDO($dsn, 'root', '', [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION, PDO::ATTR_TIMEOUT => 3]);
    echo "example_php_mariadb: ok\n";
    echo 'PHP ', PHP_VERSION, ', server ', $db->getAttribute(PDO::ATTR_SERVER_VERSION), "\n";
    foreach ($db->query('SELECT text FROM greetings ORDER BY id') as $row) {
        echo '- ', $row['text'], "\n";
    }
} catch (PDOException $e) {
    http_response_code(503);
    echo "example_php_mariadb: no answer from MariaDB 11.8 on port 3307. Start it in Tungku, then reload.\n";
    echo $e->getMessage(), "\n";
}
