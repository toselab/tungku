#!/bin/sh
BUILD=1 LOCALE_COLUMN=datlocale
case ${1:-19} in
19)
  VERSION=19.0 BUILD=2 TEST_PORT=16450
  SHA256=a89fd70efbad6a08c7dbed8d4872e3af30170d9e5ca9dc7906523be95b4e692d
  ;;
18)
  VERSION=18.7 TEST_PORT=16452
  SHA256=441dfae4280cae3e0425e5f876f80559fb0731c140f1aae22b3e5a54d0411bfd
  ;;
17)
  VERSION=17.12 TEST_PORT=16454
  SHA256=9cf136a703d8ee2f83465c43be4e9e8e7930c82b0bfba13be7e2537be769ac55
  ;;
16)
  VERSION=16.16 TEST_PORT=16456 LOCALE_COLUMN=daticulocale
  SHA256=9d5cd8633043b75740d5d59749c6b7365e6aeb53c47098b1a5e80bb18f87881a
  ;;
*) echo "usage: build.sh [19|18|17|16]"; exit 2 ;;
esac
LINE=${VERSION%%.*}
URL=https://ftp.postgresql.org/pub/source/v$VERSION/postgresql-$VERSION.tar.bz2
IPC_RUN_VERSION=20260402.0
IPC_RUN_URL=https://cpan.metacpan.org/authors/id/T/TO/TODDR/IPC-Run-$IPC_RUN_VERSION.tar.gz
IPC_RUN_SHA256=d6a326a8b1ffb19495dea4ff5a09ef138bf3562ab1b069d3fb7efbc77b9f6aca
CHECK_PORT=$((TEST_PORT + 1))

. "$(dirname "$0")/../common.sh"

dep openssl icu lz4 zstd
PKG_CONFIG_LIBDIR=$DEPS/lz4/lib/pkgconfig:$DEPS/zstd/lib/pkgconfig
tools pkg-config

dep_version() {
  find "$DEPS/$1" -maxdepth 1 -name '.built-*' | sed 's/.*\.built-//'
}

source_archive=$(fetch "$URL" "postgresql-$VERSION.tar.bz2" "$SHA256")
src=$WORK/src/postgresql-$LINE
prefix=$WORK/prefix/postgresql-$LINE
stage=$WORK/stage/postgresql-$VERSION
run="$WORK/postgresql-$LINE test run"
sock=$WORK/pgs$LINE
temporary=$WORK/pgt$LINE
rm -rf "$src" "$stage" "$prefix" "$prefix.moved" "$run" "$sock" "$temporary"
mkdir -p "$src" "$stage/LICENSES" "$stage/lib" "$prefix/lib" "$temporary"
tar -xf "$source_archive" -C "$src"
cd "$src/postgresql-$VERSION"

bundle_openssl() {
  for lib in libcrypto.3.dylib libssl.3.dylib; do
    cp "$DEPS/openssl-shared/lib/$lib" "$prefix/lib/"
    install_name_tool -id "$prefix/lib/$lib" \
      -change "$DEPS/openssl/lib/libcrypto.3.dylib" "$prefix/lib/libcrypto.3.dylib" "$prefix/lib/$lib"
    codesign --force --sign - "$prefix/lib/$lib"
  done
  ln -s libcrypto.3.dylib "$prefix/lib/libcrypto.dylib"
  ln -s libssl.3.dylib "$prefix/lib/libssl.dylib"
}

relocate() {
  find "$stage/bin" "$stage/lib" -type f | while read -r file; do
    case $file in "$stage/bin/"*) rel=@loader_path/../lib ;; *) rel=@loader_path ;; esac
    otool -L "$file" | awk -v old="$prefix/lib/" 'NR > 1 && index($1, old) == 1 {print $1}' | sort -u |
      while read -r old; do
        install_name_tool -change "$old" "$rel/$(basename "$old")" "$file"
      done
    id=$(otool -D "$file" | tail -n +2)
    [ -z "$id" ] || install_name_tool -id "@rpath/$(basename "$id")" "$file"
  done
}

check_counts() {
  awk -v name="$1" '/^# All [0-9]+ tests passed/ {suites++; tests += $3}
    END {printf "ok   %s counts: %d suites, %d tests passed\n", name, suites, tests}' "$WORK/logs/$1.log"
}

tap_counts() {
  awk -v name="postgresql-$LINE-tap" '/^Files=/ {gsub(/[^0-9 ]/, " "); files += $1; tests += $2}
    /^Result: FAIL/ {failed++}
    /Bail out!|Bailout called/ {stopped++}
    /\(Wstat: / && !/Wstat: 0 Tests: [0-9]+ Failed: 0\)/ {print "FAIL " $0}
    END {printf "%s %s counts: %d files, %d tests, %d failed runs, %d stopped early\n",
      files ? "ok  " : "FAIL", name, files, tests, failed, stopped; exit !files}' "$WORK/logs/postgresql-$LINE-tap.log"
}

step postgresql-$LINE-openssl bundle_openssl
step postgresql-$LINE-configure ./configure --prefix="$prefix" --with-icu --with-ssl=openssl --with-lz4 \
  --with-zstd --with-libxml --with-uuid=e2fs \
  --with-includes="$DEPS/openssl-shared/include" --with-libraries="$prefix/lib" \
  ICU_CFLAGS="-I$DEPS/icu/include -DU_STATIC_IMPLEMENTATION" \
  ICU_LIBS="-L$DEPS/icu/lib -licui18n -licuuc -licudata -lc++" \
  XML2_CFLAGS="-I$SDK/usr/include/libxml2" XML2_LIBS=-lxml2
step postgresql-$LINE-make make -j"$JOBS" world-bin
step postgresql-$LINE-install make install-world-bin
step postgresql-$LINE-check-world env TMPDIR="$temporary" make -j"$JOBS" check-world \
  EXTRA_REGRESS_OPTS=--port=$CHECK_PORT
check_counts postgresql-$LINE-check-world
step postgresql-$LINE-check-icu env TMPDIR="$temporary" make -C src/test/regress check ENCODING=UTF8 \
  NO_LOCALE=1 EXTRA_REGRESS_OPTS=--port=$CHECK_PORT
check_counts postgresql-$LINE-check-icu
grep -q '^ok .*collate\.icu\.utf8' "$WORK/logs/postgresql-$LINE-check-icu.log" &&
  [ "$(wc -l <src/test/regress/results/collate.icu.utf8.out)" -gt 1000 ] ||
  { echo "FAIL postgresql-$LINE-check-icu: the ICU collation test did not run"; exit 1; }

if [ "${UPSTREAM_TESTS:-}" = 1 ]; then
  tar -xf "$(fetch "$IPC_RUN_URL" "IPC-Run-$IPC_RUN_VERSION.tar.gz" "$IPC_RUN_SHA256")" -C "$src"
  suite postgresql-$LINE-tap '' env PERL5LIB="$src/IPC-Run-$IPC_RUN_VERSION/lib" make -k -j"$JOBS" \
    check-world enable_tap_tests=yes PROVE=/usr/bin/prove EXTRA_REGRESS_OPTS=--port=$CHECK_PORT
  tap_counts
fi

cp -R "$prefix/bin" "$prefix/share" "$stage/"
cp -R "$prefix"/lib/*.dylib "$stage/lib/"
rm -rf "$stage/share/doc" "$stage/lib/libssl.dylib" "$stage/lib/libcrypto.dylib"
step postgresql-$LINE-relocate relocate
cp COPYRIGHT "$stage/LICENSES/postgresql"
for name in openssl icu lz4 zstd; do cp "$DEPS/$name/LICENSES/$name" "$stage/LICENSES/"; done
cat >"$stage/BUILD-INFO.json" <<JSON
{"name": "postgresql", "version": "$VERSION", "source": "$URL", "sourceSha256": "$SHA256", "libraries": {"openssl": "$(dep_version openssl)", "icu": "$(dep_version icu)", "lz4": "$(dep_version lz4)", "zstd": "$(dep_version zstd)"}, "deploymentTarget": "$MACOSX_DEPLOYMENT_TARGET", "sdk": "$(xcrun --show-sdk-version)"}
JSON
gate "$stage"
sign "$stage"
pack postgresql "$VERSION" PostgreSQL

mkdir -p "$run" "$sock"
tar -xf "$OUT/postgresql-$VERSION-arm64.tar.gz" -C "$run"
mv "$prefix" "$prefix.moved"
if lsof -nP -iTCP:$TEST_PORT -sTCP:LISTEN >/dev/null; then
  echo "FAIL test: port $TEST_PORT is in use"
  exit 1
fi
[ ${#sock} -lt 100 ] || { echo "FAIL test: socket folder path is ${#sock} bytes"; exit 1; }
pg="$run/postgresql-$VERSION/bin"
data="$run/data"
export PGCLIENTENCODING=UTF8 PGUSER=postgres PGPORT=$TEST_PORT
sql() {
  database=$1
  shift
  "$pg/psql" -X -q -At -v ON_ERROR_STOP=1 "host=127.0.0.1 sslmode=require dbname=$database" "$@"
}
expect() {
  [ "$2" = "$3" ] || { echo "FAIL test: $1: got '$2', expected '$3'"; exit 1; }
}
smoke() {
  "$pg/initdb" -D "$data" -U postgres --auth=trust -E UTF8 --locale=en_US.UTF-8 \
    --locale-provider=icu --icu-locale=en-US --no-instructions
  /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj /CN=localhost \
    -keyout "$data/server.key" -out "$data/server.crt"
  chmod 600 "$data/server.key"
  "$pg/pg_ctl" -D "$data" -l "$run/server.log" -w -t 60 \
    -o "-p $TEST_PORT -h 127.0.0.1 -k $sock -l" start
}
step postgresql-$LINE-test-start smoke
pid=$(head -1 "$data/postmaster.pid")
trap 'kill $pid 2>/dev/null' EXIT
"$pg/psql" -X -q -h "$sock" -d postgres -c "CREATE DATABASE smoke" -c "CREATE DATABASE restored"
sql smoke -c "CREATE EXTENSION pg_trgm" -c "CREATE EXTENSION hstore" -c 'CREATE EXTENSION "uuid-ossp"' \
  -c "CREATE TABLE words (id int PRIMARY KEY, word text COMPRESSION lz4, tags hstore)" \
  -c "INSERT INTO words VALUES (1, 'héllo', 'lang=>fr'), (2, '日本語', 'lang=>ja'), (3, 'বাংলা', 'lang=>bn'), (4, 'Zebra', NULL), (5, 'apple', NULL)"
expect "UTF-8 rows" "$(sql smoke -c "SELECT count(*), sum(char_length(word)), min(id) FILTER (WHERE word = '日本語') FROM words WHERE id < 4")" "3|13|2"
expect "ICU locale" "$(sql smoke -c "SELECT datlocprovider, $LOCALE_COLUMN, (SELECT string_agg(word, ',' ORDER BY word) FROM words WHERE id > 3) FROM pg_database WHERE datname = 'smoke'")" "i|en-US|apple,Zebra"
expect "TLS" "$(sql smoke -c "SELECT ssl, version FROM pg_stat_ssl WHERE pid = pg_backend_pid()")" "t|TLSv1.3"
expect "extensions" "$(sql smoke -c "SELECT similarity('hello', 'hallo') > 0, tags -> 'lang', length(uuid_generate_v4()::text), xml_is_well_formed('<a/>') FROM words WHERE id = 2")" "t|ja|36|t"
"$pg/pg_dump" -h 127.0.0.1 -Fc --compress=zstd -f "$run/smoke.dump" smoke
"$pg/pg_restore" -h 127.0.0.1 -d restored "$run/smoke.dump"
expect "restore" "$(sql restored -c "SELECT count(*), string_agg(word, ' ' ORDER BY id) FROM words")" "5|héllo 日本語 বাংলা Zebra apple"
"$pg/pg_ctl" -D "$data" -m fast -w -s stop
if kill -0 "$pid" 2>/dev/null; then
  echo "FAIL test: process $pid still runs after pg_ctl stop"
  exit 1
fi
trap - EXIT
rm -rf "$run" "$sock" "$temporary" "$prefix.moved"
echo "ok   test (initdb with ICU en-US, UTF-8 rows, TLS 1.3, pg_trgm, hstore, uuid-ossp, lz4, xml, zstd dump and restore, pg_ctl stop; path with a space, build prefix moved away)"
cat "$OUT/postgresql-$VERSION.json"
