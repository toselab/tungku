<?php
// example_php_mysql84: PHP reads a table from MySQL 8.4 on this Mac.
// The table comes from database.sql, loaded into the database example_php_mysql84.
$dsn = 'mysql:host=127.0.0.1;port=3306;dbname=example_php_mysql84';
header('Content-Type: text/plain; charset=utf-8');
try {
    $db = new PDO($dsn, 'root', '', [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION, PDO::ATTR_TIMEOUT => 3]);
    echo "example_php_mysql84: ok\n";
    echo 'PHP ', PHP_VERSION, ', server ', $db->getAttribute(PDO::ATTR_SERVER_VERSION), "\n";
    foreach ($db->query('SELECT text FROM greetings ORDER BY id') as $row) {
        echo '- ', $row['text'], "\n";
    }
} catch (PDOException $e) {
    http_response_code(503);
    echo "example_php_mysql84: no answer from MySQL 8.4 on port 3306. Start it in Tungku, then reload.\n";
    echo $e->getMessage(), "\n";
}
