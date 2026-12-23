<?php
$dir = $argv[1];
$check = function (string $what, bool $passed) {
    if (!$passed) {
        fwrite(STDERR, "FAIL $what\n");
        exit(1);
    }
};

$check('intl number', (new NumberFormatter('de_DE', NumberFormatter::DECIMAL))->format(1234567.5) === '1.234.567,5');
$check('intl date', (new IntlDateFormatter('fr_FR', IntlDateFormatter::LONG, IntlDateFormatter::NONE, 'UTC'))->format(0) === '1 janvier 1970');

$image = imagecreatetruecolor(8, 8);
imagefill($image, 0, 0, imagecolorallocate($image, 200, 30, 30));
$check('gd write', imagepng($image, "$dir/gd.png") && imagejpeg($image, "$dir/gd.jpg"));
$check('gd read', imagesx(imagecreatefrompng("$dir/gd.png")) === 8 && imagesx(imagecreatefromjpeg("$dir/gd.jpg")) === 8);

$zip = new ZipArchive();
$check('zip write', $zip->open("$dir/test.zip", ZipArchive::CREATE) === true && $zip->addFromString('hello.txt', 'hello zip') && $zip->close());
$check('zip read', $zip->open("$dir/test.zip") === true && $zip->getFromName('hello.txt') === 'hello zip');
$check('zip aes write', $zip->open("$dir/aes.zip", ZipArchive::CREATE) === true && $zip->addFromString('secret.txt', 'hello aes') && $zip->setEncryptionName('secret.txt', ZipArchive::EM_AES_256, 'pw') && $zip->close());
$check('zip aes locked', $zip->open("$dir/aes.zip") === true && $zip->statName('secret.txt')['encryption_method'] === ZipArchive::EM_AES_256 && $zip->getFromName('secret.txt') === false);
$check('zip aes read', $zip->setPassword('pw') && $zip->getFromName('secret.txt') === 'hello aes');

$key = sodium_crypto_secretbox_keygen();
$nonce = random_bytes(SODIUM_CRYPTO_SECRETBOX_NONCEBYTES);
$check('sodium', sodium_crypto_secretbox_open(sodium_crypto_secretbox('secret', $nonce, $key), $nonce, $key) === 'secret');

$check('mbstring', mb_strtoupper('größe') === 'GRÖSSE' && mb_strlen('größe') === 5 && (!function_exists('mb_ereg') || @mb_ereg('^\p{L}+$', 'größe')));

$key = random_bytes(32);
$iv = random_bytes(12);
$sealed = openssl_encrypt('secret', 'aes-256-gcm', $key, OPENSSL_RAW_DATA, $iv, $tag);
$check('openssl', $sealed !== 'secret' && openssl_decrypt($sealed, 'aes-256-gcm', $key, OPENSSL_RAW_DATA, $iv, $tag) === 'secret');

$drivers = PDO::getAvailableDrivers();
sort($drivers);
$check('pdo drivers', $drivers === ['mysql', 'pgsql', 'sqlite']);
$check('pdo sqlite', (new PDO('sqlite::memory:'))->query('select 6 * 7')->fetchColumn() == 42);
$check('mysqli', extension_loaded('mysqli') && class_exists('mysqli') && function_exists('pg_connect'));
$check('opcache', opcache_get_status(false)['opcache_enabled']);
