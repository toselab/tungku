<?php

/**
 * Taken from phpMyAdmin (libraries/vendor_config.php), which is under the
 * GNU General Public License, version 2 only (GPL-2.0-only, see LICENSE).
 * Changed on 2026-12-19: the settings, the temporary files and the custom
 * header and footer are read from a folder outside the program, PHP's
 * messages are not shown on the pages, and no version check is made.
 */

declare(strict_types=1);

if (! defined('PHPMYADMIN')) {
    exit;
}

ini_set('display_errors', '0');

$data = dirname($_SERVER['DOCUMENT_ROOT'], 2) . '/services/phpmyadmin/';

return [
    'autoloadFile' => ROOT_PATH . 'vendor/autoload.php',
    'tempDir' => $data . 'tmp/',
    'changeLogFile' => ROOT_PATH . 'ChangeLog',
    'licenseFile' => ROOT_PATH . 'LICENSE',
    'sqlDir' => ROOT_PATH . 'sql/',
    'configFile' => $data . 'config.inc.php',
    'customHeaderFile' => $data . 'config.header.inc.php',
    'customFooterFile' => $data . 'config.footer.inc.php',
    'versionCheckDefault' => false,
    'localePath' => ROOT_PATH . 'locale/',
    'cacheDir' => ROOT_PATH . 'libraries/cache/',
    'versionSuffix' => '',
];
