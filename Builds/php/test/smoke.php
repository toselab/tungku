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
$check('gd webp', imagewebp($image, "$dir/gd.webp") && getimagesize("$dir/gd.webp")['mime'] === 'image/webp' && imagesx(imagecreatefromwebp("$dir/gd.webp")) === 8);
$check('gd avif', PHP_VERSION_ID < 80100 || (imageavif($image, "$dir/gd.avif") && getimagesize("$dir/gd.avif")['mime'] === 'image/avif' && imagesx(imagecreatefromavif("$dir/gd.avif")) === 8));
$page = imagecreatetruecolor(200, 40);
imagettftext($page, 20, 0, 5, 30, imagecolorallocate($page, 255, 255, 255), '/System/Library/Fonts/Supplemental/Arial.ttf', 'Hello');
$lit = 0;
for ($x = 0; $x < 200; $x++) {
    for ($y = 0; $y < 40; $y++) {
        $lit += imagecolorat($page, $x, $y) !== 0 ? 1 : 0;
    }
}
$check('gd freetype', $lit > 100 && $lit < 4000);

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

$check('calendar', cal_days_in_month(CAL_GREGORIAN, 2, 2024) === 29);
$check('gmp', gmp_strval(gmp_add('99999999999999999999', 1)) === '100000000000000000000');
$check('ffi', FFI::cdef('int abs(int);')->abs(-42) === 42);
$handlers = dba_handlers();
sort($handlers);
$check('dba handlers', $handlers === ['cdb', 'cdb_make', 'flatfile', 'inifile']);
$dba = dba_open("$dir/test.db", 'c', 'flatfile');
$check('dba', dba_insert('key', 'value', $dba) && dba_fetch('key', $dba) === 'value');
dba_close($dba);
$check('ftp', function_exists('ftp_connect') && function_exists('ftp_ssl_connect'));

$private = 0;
$block = shmop_open($private, 'c', 0600, 16);
$check('shmop', shmop_write($block, 'shared', 0) === 6 && shmop_read($block, 0, 6) === 'shared' && shmop_delete($block));
$semaphore = sem_get($private, 1, 0600);
$check('sysvsem', sem_acquire($semaphore) && sem_release($semaphore) && sem_remove($semaphore));
$queue = msg_get_queue(ftok("$dir/gd.png", 'q'), 0600);
$check('sysvmsg', msg_send($queue, 1, 'message') && msg_receive($queue, 1, $type, 1024, $message) && $message === 'message' && msg_remove_queue($queue));
$memory = shm_attach($private, 1024, 0600);
$check('sysvshm', shm_put_var($memory, 1, 'value') && shm_get_var($memory, 1) === 'value' && shm_remove($memory));
