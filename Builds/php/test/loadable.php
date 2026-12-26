<?php
[, $name, $version, $dir] = $argv;
$checks = [
    'xdebug' => function () {
        return in_array('develop', xdebug_info('mode'), true);
    },
    'apcu' => function () {
        return apcu_store('key', 'value') && apcu_fetch('key') === 'value';
    },
    'redis' => function () {
        return class_exists('Redis') && class_exists('RedisCluster');
    },
    'memcached' => function () {
        return class_exists('Memcached') && Memcached::HAVE_SESSION && !Memcached::HAVE_SASL
            && !Memcached::HAVE_IGBINARY && !Memcached::HAVE_MSGPACK;
    },
    'imagick' => function () use ($dir) {
        $image = new Imagick();
        $image->newImage(8, 8, new ImagickPixel('red'));
        foreach (['png', 'jpeg', 'webp'] as $format) {
            $image->setImageFormat($format);
            $image->writeImage("$dir/imagick.$format");
            if (getimagesize("$dir/imagick.$format")['mime'] !== "image/$format") {
                return false;
            }
        }
        return true;
    },
    'pcov' => function () {
        return function_exists('pcov\\collect') && ini_get('pcov.enabled') === '1';
    },
    'igbinary' => function () {
        return igbinary_unserialize(igbinary_serialize(['key' => [1, 2.5]])) === ['key' => [1, 2.5]];
    },
    'msgpack' => function () {
        return msgpack_unpack(msgpack_pack(['key' => [1, 2.5]])) === ['key' => [1, 2.5]];
    },
    'ast' => function () {
        return ast\parse_code('<?php 1 + 1;', max(ast\get_supported_versions()))->kind === ast\AST_STMT_LIST;
    },
    'excimer' => function () {
        $fired = false;
        $timer = new ExcimerTimer();
        $timer->setInterval(0.01);
        $timer->setCallback(function () use (&$fired) {
            $fired = true;
        });
        $timer->start();
        for ($end = microtime(true) + 5; !$fired && microtime(true) < $end;) {
            usleep(1000);
        }
        return $fired;
    },
    'xhprof' => function () {
        xhprof_enable();
        usleep(1);
        return isset(xhprof_disable()['main()']['wt']);
    },
    'uuid' => function () {
        return uuid_is_valid(uuid_create()) && uuid_create() !== uuid_create();
    },
    'yaml' => function () {
        return yaml_parse(yaml_emit(['key' => [1, 'two']])) === ['key' => [1, 'two']];
    },
    'zstd' => function () {
        return zstd_uncompress(zstd_compress('value')) === 'value';
    },
    'mailparse' => function () {
        $mail = mailparse_msg_create();
        mailparse_msg_parse($mail, "Subject: Hello\r\nContent-Type: text/plain\r\n\r\nText\r\n");
        return mailparse_msg_get_part_data($mail)['headers']['subject'] === 'Hello';
    },
    'ds' => function () {
        return (new Ds\Map(['key' => 'value']))->get('key') === 'value';
    },
    'timezonedb' => function () use ($version) {
        return timezone_version_get() === $version && (new DateTimeZone('Asia/Dhaka'))->getName() === 'Asia/Dhaka';
    },
    'mongodb' => function () {
        $id = new MongoDB\BSON\ObjectId();
        return strlen((string) $id) === 24 && new MongoDB\Driver\Manager('mongodb://127.0.0.1:1/?tls=true') instanceof MongoDB\Driver\Manager;
    },
    'swoole' => function () {
        $order = '';
        Swoole\Coroutine\run(function () use (&$order) {
            go(function () use (&$order) {
                Swoole\Coroutine::sleep(0.01);
                $order .= 'b';
            });
            $order .= 'a';
        });
        return $order === 'ab' && defined('SWOOLE_SSL');
    },
    'opentelemetry' => function () {
        $seen = 0;
        OpenTelemetry\Instrumentation\hook(null, 'observed', function () use (&$seen) {
            $seen++;
        });
        observed();
        return $seen === 1;
    },
    'protobuf' => function () {
        $field = new Google\Protobuf\Internal\RepeatedField(Google\Protobuf\Internal\GPBType::INT32);
        $field[] = 7;
        return $field[0] === 7 && class_exists('Google\Protobuf\Internal\Message');
    },
];
function observed()
{
    return getmypid();
}
exit(phpversion($name) === $version && $checks[$name]() ? 0 : 1);
