<?php
header('Content-Type: text/plain');
echo 'php=', PHP_VERSION, ' sapi=', PHP_SAPI, ' opcache=', (int) opcache_get_status(false)['opcache_enabled'],
    ' ini=', php_ini_loaded_file(), "\n";
