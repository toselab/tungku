#!/bin/sh
TEST_PORT=16470
BUILD=6

. "$(dirname "$0")/../common.sh"

MINOR=${1:-}
[ -f "$ROOT/Builds/php/pins-$MINOR" ] || { echo "usage: build.sh <minor> (one of: $(ls "$ROOT/Builds/php" | sed -n 's/^pins-//p' | tr '\n' ' '))"; exit 2; }
. "$ROOT/Builds/php/pins-$MINOR"
case $MINOR in 7.*) openssl=openssl11 libpq=libpq-openssl11 ;; *) openssl=openssl libpq=libpq ;; esac
LIBRARIES="$openssl icu oniguruma libsodium libpng jpeg libzip $libpq libwebp freetype imagemagick libmemcached gmp libyaml zstd"
case $MINOR in 7.*) avif= ;; *) avif=--with-avif LIBRARIES="$LIBRARIES libaom libavif" ;; esac

started=$(date +%s)
dep $LIBRARIES
tools pkg-config autoconf autoheader autom4te
PKG_CONFIG_LIBDIR=$(for library in $LIBRARIES; do printf '%s:' "$DEPS/$library/lib/pkgconfig"; done)
PKG_CONFIG_LIBDIR=${PKG_CONFIG_LIBDIR%:}
PKG_CONFIG="$WORK/tools/pkg-config --static"
library_versions=$(for library in $LIBRARIES; do
  stamp=$(ls "$DEPS/$library"/.built-*)
  stamp=${stamp##*.built-}
  printf '"%s": "%s", ' "$library" "${stamp%%+*}"
done)

source_archive=$(fetch "$PHP_URL" "php-$PHP_VERSION.tar.xz" "$PHP_SHA256")
src=$WORK/src/php-$MINOR
prefix=$WORK/prefix/php-$MINOR
stage=$WORK/stage/php-$PHP_VERSION
rm -rf "$src" "$stage" "$prefix" "$prefix.moved"
mkdir -p "$src/php" "$stage/bin" "$stage/sbin" "$stage/LICENSES"
tar -xf "$source_archive" -C "$src/php" --strip-components=1
cd "$src/php"
case $MINOR in
8.[456]) set -- --with-pgsql --with-pdo-pgsql ;;
*)
  mkdir -p "$src/libpq/lib"
  cp -R "$DEPS/$libpq/include" "$src/libpq/"
  libtool -static -o "$src/libpq/lib/libpq.a" "$DEPS/$libpq/lib/libpq.a" \
    "$DEPS/$libpq/lib/libpgcommon_shlib.a" "$DEPS/$libpq/lib/libpgport_shlib.a" 2>/dev/null
  set -- --with-pgsql="$src/libpq" --with-pdo-pgsql="$src/libpq"
  ;;
esac
case $MINOR in
7.*)
  sed -i '' -e 's/char foobar () {}/char foobar () { return 1; }/' -e 's/^main()/int main()/' configure
  set -- "$@" --without-pcre-jit
  ;;
esac
step php-$MINOR-configure ./configure --prefix="$prefix" \
  --enable-fpm --disable-cgi --disable-phpdbg --without-pear --disable-rpath \
  --with-openssl --with-zlib --with-curl --with-libedit --with-iconv="$SDK/usr" --with-bz2="$SDK/usr" \
  --enable-mbstring --enable-bcmath --enable-pcntl --enable-sockets --enable-exif --enable-soap \
  --enable-mysqlnd --with-mysqli --with-pdo-mysql=mysqlnd \
  --with-sodium --enable-gd --with-jpeg --with-webp --with-freetype $avif --enable-intl --with-zip --with-xsl \
  --enable-calendar --enable-ftp --enable-shmop --enable-sysvmsg --enable-sysvsem --enable-sysvshm \
  --enable-dba --with-ffi --with-gmp="$DEPS/gmp" \
  PKG_CONFIG="$PKG_CONFIG" \
  LIBXML_CFLAGS="-I$SDK/usr/include/libxml2" LIBXML_LIBS=-lxml2 \
  XSL_CFLAGS="-I$SDK/usr/include" XSL_LIBS=-lxslt EXSLT_CFLAGS="-I$SDK/usr/include" EXSLT_LIBS=-lexslt \
  ZLIB_CFLAGS="-I$SDK/usr/include" ZLIB_LIBS=-lz SQLITE_CFLAGS="-I$SDK/usr/include" SQLITE_LIBS=-lsqlite3 \
  CURL_CFLAGS="-I$SDK/usr/include" CURL_LIBS=-lcurl EDIT_CFLAGS="-I$SDK/usr/include" EDIT_LIBS=-ledit \
  FFI_CFLAGS="-I$SDK/usr/include/ffi" FFI_LIBS=-lffi "$@"
case $MINOR in 7.*) sed -i '' 's/-std=c++11/-std=c++17/g' Makefile ;; esac
step php-$MINOR-make make -j"$JOBS"
# note: 7.x's FPM tests share one port, and one that finds no php-fpm signals its whole process
# group; they are left out there. The app's own tests run php-fpm of every line.
if [ "${UPSTREAM_TESTS:-}" = 1 ]; then case $MINOR in 7.*) rm -rf sapi/fpm/tests ;; esac; fi
suite php-$MINOR-suite '^(Number of tests|Tests failed|Tests passed)|\.phpt\]$' env NO_INTERACTION=1 \
  REPORT_EXIT_STATUS=0 SKIP_ONLINE_TESTS=1 SKIP_SLOW_TESTS=1 TEST_PHP_ARGS="-j$JOBS -q" \
  MYSQL_TEST_HOST=127.0.0.1 MYSQL_TEST_PORT=1 MYSQL_TEST_SOCKET=/nonexistent \
  PDO_MYSQL_TEST_DSN='mysql:host=127.0.0.1;port=1;dbname=test' \
  PGSQL_TEST_CONNSTR='host=127.0.0.1 port=1 dbname=test' \
  PDO_PGSQL_TEST_DSN='pgsql:host=127.0.0.1;port=1;dbname=test' make test
step php-$MINOR-install make install
cp "$prefix/bin/php" "$stage/bin/"
cp "$prefix/sbin/php-fpm" "$stage/sbin/"
cp LICENSE "$stage/LICENSES/php"
cp README.REDIST.BINS "$stage/LICENSES/php-bundled-libraries"
cp TSRM/LICENSE "$stage/LICENSES/tsrm"
cp sapi/fpm/LICENSE "$stage/LICENSES/fpm"
cp ext/date/lib/LICENSE.rst "$stage/LICENSES/timelib"
cp ext/fileinfo/libmagic/LICENSE "$stage/LICENSES/libmagic"
cp ext/mbstring/libmbfl/LICENSE "$stage/LICENSES/libmbfl"
cp ext/bcmath/libbcmath/LICENSE "$stage/LICENSES/libbcmath"
echo "php and php-fpm contain libmbfl and libbcmath, which are under the GNU Lesser General Public License, version 2.1 (the files libmbfl and libbcmath); their source is in the PHP source archive that BUILD-INFO.json names." >"$stage/LICENSES/lgpl-2.1-notice"
for pair in Zend/LICENSE:zend Zend/asm/LICENSE:zend-asm ext/standard/libavifinfo/LICENSE:libavifinfo \
  ext/dom/lexbor/LICENSE:lexbor ext/dom/lexbor/NOTICE:lexbor-notice ext/lexbor/LICENSE:lexbor \
  ext/lexbor/NOTICE:lexbor-notice ext/uri/uriparser/COPYING.BSD-3-Clause:uriparser \
  ext/opcache/jit/ir/LICENSE:opcache-jit-ir; do
  [ ! -f "${pair%:*}" ] || cp "${pair%:*}" "$stage/LICENSES/${pair#*:}"
done
for library in $LIBRARIES; do cp "$DEPS/$library"/LICENSES/* "$stage/LICENSES/"; done
api=$(basename "$("$prefix/bin/php-config" --extension-dir)")
mkdir -p "$stage/lib/php/extensions/$api"
[ ! -d "$prefix/lib/php/extensions/$api" ] || cp "$prefix/lib/php/extensions/$api"/*.so "$stage/lib/php/extensions/$api/"

extensions= built=
extension() {
  ext=$1 pin=$(echo "$1" | tr a-z A-Z)
  shift
  eval "ext_version=\$${pin}_VERSION ext_url=\$${pin}_URL ext_sha256=\$${pin}_SHA256"
  [ -n "$ext_version" ] || return 0
  case $MINOR in 7.*) set -- "$@" CFLAGS="-g -O2 -std=gnu17" ;; esac
  extensions="$extensions\"$ext\": \"$ext_version\", "
  built="$built $ext:$ext_version"
  extension_archive=$(fetch "$ext_url" "$ext-$ext_version.tgz" "$ext_sha256")
  mkdir "$src/$ext"
  tar -xf "$extension_archive" -C "$src/$ext" --strip-components=1
  cd "$src/$ext"
  if [ -f LICENSE ]; then cp LICENSE "$stage/LICENSES/$ext"; else cp COPYING "$stage/LICENSES/$ext"; fi
  [ ! -f THIRD_PARTY_NOTICES ] || cp THIRD_PARTY_NOTICES "$stage/LICENSES/$ext-third-party"
  find . \( -path './thirdparty/*' -o -path './third_party/*' \) \( -name 'LICENSE*' -o -name COPYING \) |
    while read -r notice; do
      cp "$notice" "$stage/LICENSES/$ext-$(echo "${notice#./third*party/}" | tr / -)"
    done
  [ -f config.m4 ] || cd extension
  step php-$MINOR-$ext-phpize "$prefix/bin/phpize"
  step php-$MINOR-$ext-configure ./configure --with-php-config="$prefix/bin/php-config" "$@"
  step php-$MINOR-$ext-make make -j"$JOBS"
  cp modules/*.so "$stage/lib/php/extensions/$api/"
}
case $MINOR in 7.*) swoole="--enable-openssl --enable-http2" ;; *) swoole= ;; esac
extension xdebug --enable-xdebug ZLIB_CFLAGS="-I$SDK/usr/include" ZLIB_LIBS=-lz
extension imagick --with-imagick="$DEPS/imagemagick"
extension apcu --enable-apcu
extension redis --enable-redis
extension memcached --enable-memcached --with-libmemcached-dir="$DEPS/libmemcached" \
  --with-zlib-dir="$SDK/usr" --enable-memcached-session --disable-memcached-sasl \
  --disable-memcached-igbinary --disable-memcached-msgpack LDFLAGS=-lc++
extension pcov --enable-pcov
extension igbinary --enable-igbinary
extension msgpack --with-msgpack
extension ast --enable-ast
extension excimer --enable-excimer
extension xhprof --enable-xhprof
extension uuid --with-uuid="$SDK/usr"
extension yaml --with-yaml="$DEPS/libyaml"
extension zstd --enable-zstd --with-libzstd
extension mailparse --enable-mailparse
extension ds --enable-ds
extension timezonedb --enable-timezonedb
extension mongodb --enable-mongodb --with-mongodb-ssl=openssl --with-mongodb-sasl=no \
  --with-mongodb-snappy=no --with-mongodb-zlib=bundled --with-mongodb-zstd=yes \
  --with-mongodb-utf8proc=bundled --with-mongodb-client-side-encryption=yes PKG_CONFIG="$PKG_CONFIG"
extension swoole --enable-swoole --enable-sockets --enable-mysqlnd --disable-brotli \
  --with-openssl-dir="$DEPS/$openssl" LDFLAGS="-L$DEPS/$openssl/lib -lssl -lcrypto" $swoole
extension opentelemetry --enable-opentelemetry
extension protobuf --enable-protobuf
echo "php and php-fpm contain GMP, used under the GNU Lesser General Public License, version 3 (the file gmp holds its text); its source is https://ftp.gnu.org/gnu/gmp/, the version that BUILD-INFO.json names." >"$stage/LICENSES/lgpl-3-notice"
if [ -n "$MEMCACHED_VERSION" ]; then
  sed '/\*\/$/q' "$src/memcached/fastlz/fastlz.c" >"$stage/LICENSES/memcached-fastlz"
  sed '/\*\/$/q' "$src/memcached/g_fmt.c" >"$stage/LICENSES/memcached-g_fmt"
fi
for pair in mongodb:utf8proc.c mongodb:jsonsl.h mongodb:common-b64.c swoole:multipart_parser.c; do
  bundled=${pair#*:} notice=$stage/LICENSES/${pair%:*}-${bundled%.*}
  [ -d "$src/${pair%:*}" ] || continue
  find "$src/${pair%:*}" -name "$bundled" -exec sed '/^#/,$d' {} + >"$notice"
  [ -s "$notice" ] || { echo "FAIL licences: no notice in $pair"; exit 1; }
done
parser=$(find "$src" -name swoole_http_parser.c)
[ -z "$parser" ] || sed '/^#/,$d' "$parser" >"$stage/LICENSES/swoole-http_parser"

programs_in "$stage" | while read -r program; do strip -x "$program"; done
extensions=${extensions%, }
cat >"$stage/BUILD-INFO.json" <<JSON
{"name": "php", "version": "$PHP_VERSION", "source": "$PHP_URL", "sourceSha256": "$PHP_SHA256", "extensionApi": "$api", "extensions": {$extensions}, "libraries": {${library_versions%, }}, "deploymentTarget": "$MACOSX_DEPLOYMENT_TARGET", "sdk": "$(xcrun --show-sdk-version)"}
JSON
gate "$stage"
sign "$stage"
pack php "$PHP_VERSION" "$PHP_LICENCE"
manifest=$OUT/php-$PHP_VERSION.json
sed -e 's/^\(  "licence": .*\)$/\1,/' -e '$d' "$manifest" >"$manifest.new"
printf '  "extensionApi": "%s",\n  "extensions": {%s}\n}\n' "$api" "$extensions" >>"$manifest.new"
mv "$manifest.new" "$manifest"

test=$ROOT/Builds/php/test
run="$WORK/test run/php-$MINOR"
rm -rf "$run"
mkdir -p "$run/conf.d" "$run/www"
tar -xf "$OUT/php-$PHP_VERSION-arm64.tar.gz" -C "$run"
mv "$prefix" "$prefix.moved"
home="$run/php-$PHP_VERSION"
cat >"$run/php.ini" <<INI
extension_dir = "$home/lib/php/extensions/$api"
opcache.enable_cli = 1
apc.enable_cli = 1
$([ ! -f "$home/lib/php/extensions/$api/opcache.so" ] || echo zend_extension=opcache)
INI
export PHP_INI_SCAN_DIR="$run/conf.d"
php() {
  "$home/bin/php" -c "$run/php.ini" "$@"
}
php -m | diff - "$test/modules-$MINOR" || { echo "FAIL test: php -m differs from $test/modules-$MINOR"; exit 1; }
"$home/sbin/php-fpm" -c "$run/php.ini" -m | grep -v '^cgi-fcgi$' | diff - "$test/modules-$MINOR" ||
  { echo "FAIL test: php-fpm -m differs from $test/modules-$MINOR plus cgi-fcgi"; exit 1; }
php "$test/smoke.php" "$run" || { echo "FAIL test: smoke.php"; exit 1; }
loadable=0
for entry in $built; do
  set -- "${entry%%:*}" extension "${entry#*:}"
  [ "$1" != xdebug ] || set -- xdebug zend_extension "$3"
  loadable=$((loadable + 1))
  [ "$(php -r "echo (int) extension_loaded('$1');")" = 0 ] || { echo "FAIL test: $1 is on without its ini line"; exit 1; }
  echo "$2=$1" >"$run/conf.d/$1.ini"
  php "$test/loadable.php" "$1" "$3" "$run" || { echo "FAIL test: $1 with its ini line"; exit 1; }
  rm "$run/conf.d/$1.ini"
done

if lsof -nP -iTCP:$TEST_PORT -sTCP:LISTEN >/dev/null; then
  echo "FAIL test: port $TEST_PORT is in use"
  exit 1
fi
sed "s/@PORT@/$TEST_PORT/" "$test/php-fpm.conf" >"$run/php-fpm.conf"
cp "$test/fpm-index.php" "$run/www/index.php"
"$home/sbin/php-fpm" --nodaemonize -p "$run" -y "$run/php-fpm.conf" -c "$run/php.ini" \
  >"$WORK/logs/php-$MINOR-test-fpm.log" 2>&1 &
pid=$!
trap 'kill $pid 2>/dev/null' EXIT
tries=0
until php "$test/fcgi.php" 127.0.0.1 $TEST_PORT "$run/www/index.php" >"$run/answer" 2>/dev/null; do
  tries=$((tries + 1))
  [ $tries -lt 50 ] || { echo "FAIL test: no FastCGI answer"; exit 1; }
  sleep 0.1
done
grep -q "php=$PHP_VERSION sapi=fpm-fcgi opcache=1 ini=$run/php.ini" "$run/answer" ||
  { echo "FAIL test: FastCGI answer"; cat "$run/answer"; exit 1; }
kill $pid
wait $pid 2>/dev/null || true
trap - EXIT
rm -rf "$run" "$prefix.moved"
rmdir "$WORK/test run" 2>/dev/null || true
echo "ok   test (php -m, php-fpm -m, intl gd zip sodium mbstring openssl pdo mysqli calendar gmp ffi dba sysv ftp, $loadable loadable extensions on and off, FastCGI request; path with a space, build prefix moved away)"
echo "ok   php $PHP_VERSION total $(($(date +%s) - started))s"
cat "$manifest"
