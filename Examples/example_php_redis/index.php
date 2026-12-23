<?php
// example_php_redis: PHP counts page views in Redis 8 with the redis extension.
// It uses database 15 and keys that start with example, nothing else.
header('Content-Type: text/plain; charset=utf-8');
try {
    $store = new Redis();
    $store->connect('127.0.0.1', 6380, 2);
    $store->select(15);
    $views = $store->incr('example:example_php_redis:views');
    echo "example_php_redis: ok\n";
    echo 'PHP ', PHP_VERSION, ', server ', $store->info('server')['redis_version'], "\n";
    echo 'Views so far: ', $views, "\n";
} catch (RedisException $e) {
    http_response_code(503);
    echo "example_php_redis: no answer from Redis 8 on port 6380. Start it in Tungku, then reload.\n";
    echo $e->getMessage(), "\n";
}
