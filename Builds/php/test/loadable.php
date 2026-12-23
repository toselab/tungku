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
        foreach (['png', 'jpeg'] as $format) {
            $image->setImageFormat($format);
            $image->writeImage("$dir/imagick.$format");
            if (getimagesize("$dir/imagick.$format")['mime'] !== "image/$format") {
                return false;
            }
        }
        return true;
    },
];
exit(phpversion($name) === $version && $checks[$name]() ? 0 : 1);
