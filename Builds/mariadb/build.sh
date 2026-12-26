#!/bin/sh
BUILD=1
case ${1:-11.8} in
11.8)
  VERSION=11.8.10 BUILD=3 TEST_PORT=16495
  SHA256=77d62a86477d5b836da960f5228eb4e13458692ab775f2ad95d55fd4a4d3b117
  ;;
11.4)
  VERSION=11.4.14 TEST_PORT=16496
  SHA256=5295025835da449871518606f50c1134047df978e43939e4553737dd078e1261
  ;;
10.11)
  VERSION=10.11.20 TEST_PORT=16497
  SHA256=ac5c003f725950a4cbf9829bd9b191b73f8ab0f2630d6dbc6292fc5244d3c7cb
  ;;
*) echo "usage: build.sh [11.8|11.4|10.11]"; exit 2 ;;
esac
LINE=${VERSION%.*}
URL=https://archive.mariadb.org/mariadb-$VERSION/source/mariadb-$VERSION.tar.gz
FMT_VERSION=12.2.1
FMT_URL=https://github.com/fmtlib/fmt/releases/download/$FMT_VERSION/fmt-$FMT_VERSION.zip
FMT_SHA256=870a49acec5bcdab236aeea834ebd7f0b8548a7d8cea33c996b6873a37f2d50c
INSTALL_PREFIX=/var/empty/mariadb

. "$(dirname "$0")/../common.sh"

dep pcre2 gnutls
tools cmake pkg-config
export PKG_CONFIG_LIBDIR=$DEPS/pcre2/lib/pkgconfig LIBRARY_PATH=$DEPS/pcre2/lib
source_archive=$(fetch "$URL" "mariadb-$VERSION.tar.gz" "$SHA256")
fmt_archive=$(fetch "$FMT_URL" "fmt-$FMT_VERSION.zip" "$FMT_SHA256")
src=$WORK/src/mariadb-$LINE
prefix=$WORK/prefix/mariadb-$LINE
stage=$WORK/stage/mariadb-$VERSION
client_tls="$DEPS/gnutls/lib/libgnutls.a;$DEPS/nettle/lib/libhogweed.a;$DEPS/nettle/lib/libnettle.a"
client_tls="$client_tls;$DEPS/libtasn1/lib/libtasn1.a;$DEPS/gmp/lib/libgmp.a"
client_tls="$client_tls;-framework Security;-framework CoreFoundation"
rm -rf "$src" "$src.moved" "$stage" "$prefix" "$prefix.moved"
mkdir -p "$src/build" "$stage/bin" "$stage/lib" "$stage/scripts" "$stage/LICENSES"
tar -xf "$source_archive" -C "$src"
unzip -q "$fmt_archive" -d "$src"
cd "$src/build"
step mariadb-$LINE-configure cmake "../mariadb-$VERSION" \
  -DCMAKE_INSTALL_PREFIX="$INSTALL_PREFIX" -DCMAKE_BUILD_TYPE=RelWithDebInfo \
  -DCMAKE_C_FLAGS="-ffile-prefix-map=$src=. -I$DEPS/nettle/include -I$DEPS/gmp/include" -DCMAKE_CXX_FLAGS="-ffile-prefix-map=$src=." \
  -DMYSQL_MAINTAINER_MODE=NO \
  -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_SYSROOT="$SDK" \
  -DCMAKE_IGNORE_PREFIX_PATH="/opt/homebrew;/usr/local;/opt/local;/sw" \
  -DCMAKE_FIND_FRAMEWORK=LAST \
  -DWITH_SSL=bundled -DWITH_ZLIB=system -DWITH_PCRE=system \
  -DGNUTLS_INCLUDE_DIR="$DEPS/gnutls/include" -DGNUTLS_LIBRARY:STRING="$client_tls" \
  -DNETTLE_INCLUDE_DIR="$DEPS/nettle/include" -DNETTLE_LIBRARY="$DEPS/nettle/lib/libnettle.a" \
  -DHOGWEED_LIBRARY="$DEPS/nettle/lib/libhogweed.a" \
  -DPCRE2_INCLUDE_DIR="$DEPS/pcre2/include" \
  -DWITH_LIBFMT=system -DLIBFMT_INCLUDE_DIR="$src/fmt-$FMT_VERSION/include" \
  -DWITH_UNIT_TESTS=OFF -DWITH_EMBEDDED_SERVER=OFF -DWITH_WSREP=OFF -DWITH_MARIABACKUP=OFF \
  -DWITH_SYSTEMD=no -DWITH_NUMA=OFF -DWITH_SBOM=OFF -DINSTALL_MYSQLTESTDIR= \
  -DPLUGIN_MROONGA=NO -DPLUGIN_ROCKSDB=NO -DPLUGIN_SPIDER=NO -DPLUGIN_CONNECT=NO \
  -DPLUGIN_OQGRAPH=NO -DPLUGIN_COLUMNSTORE=NO -DPLUGIN_S3=NO -DPLUGIN_SPHINX=NO \
  -DPLUGIN_DUCKDB=NO -DPLUGIN_EXAMPLE=NO -DPLUGIN_TEST_SQL_DISCOVERY=NO \
  -DPLUGIN_FEEDBACK=NO -DPLUGIN_HANDLERSOCKET=NO -DPLUGIN_HASHICORP_KEY_MANAGEMENT=NO \
  -DPLUGIN_AUTH_PAM=NO -DPLUGIN_AUTH_PAM_V1=NO -DPLUGIN_AUTH_GSSAPI=NO \
  -DCLIENT_PLUGIN_AUTH_GSSAPI_CLIENT=OFF -DPLUGIN_PROVIDER_BZIP2=NO -DPLUGIN_PROVIDER_LZ4=NO \
  -DPLUGIN_PROVIDER_LZMA=NO -DPLUGIN_PROVIDER_LZO=NO -DPLUGIN_PROVIDER_SNAPPY=NO
step mariadb-$LINE-make make -j"$JOBS"
suite mariadb-$LINE-suite '^(Completed|Failing test)' sh -c 'cd mysql-test && exec perl "$@"' suite \
  mariadb-test-run.pl --force --max-test-fail=0 --parallel="$JOBS" --suite=main \
  --build-thread=300 --vardir="$WORK/suite/var" --tmpdir="$WORK/suite/t"
install_parts() {
  for part in Server Client ClientPlugins Common Server_Scripts; do
    DESTDIR=$prefix cmake -DCMAKE_INSTALL_COMPONENT=$part -P cmake_install.cmake || return 1
  done
}
step mariadb-$LINE-install install_parts
from=$prefix$INSTALL_PREFIX
for tool in mariadbd mariadb mariadb-dump mariadb-admin mariadb-upgrade mariadb-check \
  mariadb-binlog my_print_defaults resolveip; do
  cp "$from/bin/$tool" "$stage/bin/"
done
cp "$from/scripts/mariadb-install-db" "$stage/scripts/"
cp -R "$from/lib/plugin" "$stage/lib/"
cp -R "$from/share" "$stage/"
programs_in "$stage" | while read -r program; do strip -S "$program"; done
leak=$(grep -rl -e "$WORK" "$stage" || true)
[ -z "$leak" ] || { echo "FAIL stage: build path inside $leak"; exit 1; }
cp "$src/mariadb-$VERSION/COPYING" "$stage/LICENSES/mariadb"
cp "$src/mariadb-$VERSION/THIRDPARTY" "$stage/LICENSES/mariadb-thirdparty"
cp "$src/mariadb-$VERSION/libmariadb/COPYING.LIB" "$stage/LICENSES/libmariadb"
cp "$src/fmt-$FMT_VERSION/LICENSE" "$stage/LICENSES/fmt"
wolfssl=$src/mariadb-$VERSION/extra/wolfssl/wolfssl
cp "$wolfssl/COPYING" "$stage/LICENSES/wolfssl"
cp "$wolfssl/LICENSING" "$stage/LICENSES/wolfssl-licensing"
cp "$DEPS/pcre2/LICENSES/pcre2" "$DEPS"/gnutls/LICENSES/* "$DEPS/nettle/LICENSES/nettle" \
  "$DEPS/libtasn1/LICENSES/libtasn1" "$DEPS/gmp/LICENSES/gmp" "$stage/LICENSES/"
client_tls=$(libmariadb/mariadb_config/mariadb_config --tlsinfo)
case "$client_tls" in GnuTLS*) ;; *) echo "FAIL stage: the client's TLS is $client_tls"; exit 1 ;; esac
wolfssl_version=$(sed -n 's/^#define LIBWOLFSSL_VERSION_STRING *"\(.*\)"/\1/p' \
  "$wolfssl/wolfssl/version.h")
built() { ls -a "$DEPS/$1" | sed -n 's/^\.built-//p'; }
cat >"$stage/BUILD-INFO.json" <<JSON
{"name": "mariadb", "version": "$VERSION", "source": "$URL", "sourceSha256": "$SHA256", "libraries": {"wolfssl": "$wolfssl_version, bundled, in the server", "gnutls": "$(built gnutls), in the client", "nettle": "$(built nettle)", "libtasn1": "$(built libtasn1)", "gmp": "$(built gmp)", "pcre2": "$(built pcre2)", "fmt": "$FMT_VERSION", "fmtSha256": "$FMT_SHA256", "zlib": "macOS", "libedit": "macOS"}, "deploymentTarget": "$MACOSX_DEPLOYMENT_TARGET", "sdk": "$(xcrun --show-sdk-version)"}
JSON
gate "$stage"
sign "$stage"
pack mariadb "$VERSION" GPL-2.0-only

run="$WORK/test run mariadb-$LINE"
base="$run/mariadb-$VERSION"
socket="$run/s/my.sock"
export TMPDIR="$WORK/mariadb-$LINE-test-tmp"
rm -rf "$run" "$TMPDIR"
mkdir -p "$run/s" "$TMPDIR"
tar -xf "$OUT/mariadb-$VERSION-arm64.tar.gz" -C "$run"
cd "$WORK"
mv "$prefix" "$prefix.moved"
mv "$src" "$src.moved"
[ ${#socket} -lt 100 ] || { echo "FAIL test: socket path is ${#socket} bytes"; exit 1; }
if lsof -nP -iTCP:$TEST_PORT -sTCP:LISTEN >/dev/null; then
  echo "FAIL test: port $TEST_PORT is in use"
  exit 1
fi
initialise() (
  cd "$base" && scripts/mariadb-install-db --no-defaults --basedir=. --datadir="$run/data" \
    --auth-root-authentication-method=normal --skip-test-db
)
step mariadb-$LINE-test-init initialise
"$base/bin/mariadbd" --no-defaults --basedir="$base" --datadir="$run/data" --port=$TEST_PORT \
  --bind-address=127.0.0.1 --socket="$socket" --pid-file="$run/s/mariadbd.pid" \
  --tmpdir="$TMPDIR" --secure-file-priv="$TMPDIR" >"$WORK/logs/mariadb-$LINE-test.log" 2>&1 &
pid=$!
trap 'kill $pid 2>/dev/null' EXIT
local_socket() {
  program=$base/bin/$1
  shift
  "$program" --no-defaults --protocol=SOCKET --socket="$socket" --user=root "$@"
}
tcp() {
  program=$base/bin/$1
  shift
  "$program" --no-defaults --protocol=TCP --host=127.0.0.1 --port=$TEST_PORT --user=root \
    --skip-ssl-verify-server-cert "$@"
}
sql() { tcp mariadb --batch --skip-column-names "$@"; }
tries=0
until local_socket mariadb-admin ping >/dev/null 2>&1; do
  tries=$((tries + 1))
  [ $tries -lt 300 ] && kill -0 $pid 2>/dev/null || { echo "FAIL test: no answer"; exit 1; }
  sleep 0.1
done
listening=$(lsof -nP -a -p $pid -iTCP -sTCP:LISTEN | awk 'NR > 1 {print $9}')
[ "$listening" = "127.0.0.1:$TEST_PORT" ] || { echo "FAIL test: listens on $listening"; exit 1; }
count="select concat(count(*), ' rows, ', sum(char_length(v)), ' characters, ', sum(length(v)),
  ' bytes') from t"
sql -e "create database smoke character set utf8mb4;
  create table smoke.t (id int primary key, v varchar(20)) character set utf8mb4;
  insert into smoke.t values (1, 'hello'), (2, _utf8mb4 x'E0A6ACE0A6BE'), (3, _utf8mb4 x'F09F9982');
  create database smoke_copy"
first=$(sql smoke -e "$count")
[ "$first" = "3 rows, 8 characters, 15 bytes" ] || { echo "FAIL test: read $first"; exit 1; }
tcp mariadb-dump --default-character-set=utf8mb4 smoke >"$run/dump.sql"
tcp mariadb smoke_copy <"$run/dump.sql"
copy=$(sql smoke_copy -e "$count")
[ "$copy" = "$first" ] || { echo "FAIL test: reloaded $copy"; exit 1; }
reported=$(sql -e "select concat(version(), ', ', @@version_ssl_library, ', regexp ',
  regexp_replace('abc', 'b+', 'X'), ', ', sformat('fmt {}', 'ok'))")
step mariadb-$LINE-test-upgrade local_socket mariadb-upgrade --force
local_socket mariadb-admin shutdown
wait $pid 2>/dev/null || true
! kill -0 $pid 2>/dev/null || { echo "FAIL test: $pid still runs"; exit 1; }
trap - EXIT
rm -rf "$run" "$TMPDIR" "$prefix.moved" "$src.moved"
echo "ok   test (mariadbd $reported: initialise, $first, mariadb-dump and reload, shutdown;" \
  "path with a space, build prefix and source moved away)"
cat "$OUT/mariadb-$VERSION.json"
