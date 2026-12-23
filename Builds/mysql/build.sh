#!/bin/sh
LINE=${1:?usage: build.sh <line>, for example 8.4}
. "$(dirname "$0")/pins-$LINE"
BUILD=2

. "$(dirname "$0")/../common.sh"

inspect() {
  dangling=$(find "$1" -type l ! -exec test -e {} \; -print)
  [ -z "$dangling" ] || { echo "FAIL inspect: dangling $dangling"; exit 1; }
  find "$1" -type f | sort | while read -r file; do
    file -b "$file" | grep -q '^Mach-O' || continue
    id=$(otool -D "$file" | tail -n +2)
    links=$(otool -L "$file" | tail -n +2 | awk '{print $1}' | grep -v -x -F "${id:-=}" || true)
    bad=$(echo "$links" |
      grep -v -E '^(/usr/lib/|/System/Library/|@loader_path/|@rpath/|@executable_path/)' || true)
    [ -z "$bad" ] || { echo "FAIL inspect: $file links $bad" >&2; exit 1; }
    for link in $links; do
      case $link in @loader_path/*)
        [ -e "$(dirname "$file")/${link#@loader_path/}" ] ||
          { echo "FAIL inspect: $file misses $link" >&2; exit 1; } ;;
      esac
    done
    codesign --verify --strict "$file" || { echo "FAIL inspect: $file signature" >&2; exit 1; }
    team=$(codesign -dvv "$file" 2>&1 | awk -F= '$1 == "TeamIdentifier" {print $2}')
    [ "$team" = "$TEAM" ] || { echo "FAIL inspect: $file signed by ${team:-nobody}" >&2; exit 1; }
    minos=$(vtool -show-build "$file" | awk '$1 == "minos" {print $2}')
    echo "${file#"$1"/} minos=$minos team=$team links:" $links
  done >"$2"
  echo "ok   inspect $(wc -l <"$2" | tr -d ' ') Mach-O files, Oracle's signatures valid ($2)"
}

archive=$(fetch "$URL" "$(basename "$URL")" "$SHA256")
[ "$(md5 -q "$archive")" = "$MD5" ] || { echo "FAIL fetch: MD5 differs from Oracle's"; exit 1; }
echo "ok   fetch $(basename "$URL") (Oracle's MD5 and our SHA-256)"
src=$WORK/src/mysql-$LINE
stage=$WORK/stage/mysql-$VERSION
rm -rf "$src" "$src.moved" "$stage"
mkdir -p "$src" "$stage/bin" "$stage/LICENSES"
step mysql-$LINE-unpack tar -xf "$archive" -C "$src" --strip-components=1
for tool in mysqld mysql mysqldump mysqladmin mysql_upgrade mysqlcheck mysqlbinlog; do
  [ ! -f "$src/bin/$tool" ] || cp -p "$src/bin/$tool" "$stage/bin/"
done
find "$src/bin" -type l -exec cp -R {} "$stage/bin/" \;
cp -R "$src/lib" "$src/share" "$stage/"
cp "$src/LICENSE" "$stage/LICENSES/mysql"
rm -rf "$stage"/lib/*.a "$stage/lib/pkgconfig" "$stage/lib/mecab" "$stage/lib/plugin/debug" \
  "$stage/lib/plugin/libpluginmecab.so" "$stage"/lib/libmysqlclient* "$stage/share/aclocal"
files=$WORK/logs/mysql-$LINE-files.txt
inspect "$stage" "$files"
MACOSX_DEPLOYMENT_TARGET=$(sed 's/.* minos=\([0-9.]*\) .*/\1/' "$files" |
  sort -t. -k1,1n -k2,2n | tail -1)
cat >"$stage/BUILD-INFO.json" <<JSON
{"name": "mysql", "version": "$VERSION", "source": "$URL", "sourcePage": "$PAGE", "sourceMd5": "$MD5", "sourceSha256": "$SHA256", "builtBy": "Oracle", "signedBy": "Developer ID, team $TEAM", "minimumMacOS": "$MACOSX_DEPLOYMENT_TARGET"}
JSON
top=$(basename "$URL" .tar.gz)
listed() { sed "s|.*|\"$top/&\"|" | paste -sd, -; }
only=$({ ls "$stage/bin" | sed 's|^|bin/|'; echo lib; echo share; } | listed)
without=$({
  (cd "$src" && ls -d lib/*.a lib/libmysqlclient*) | sort -u
  printf '%s\n' lib/pkgconfig lib/mecab lib/plugin/debug lib/plugin/libpluginmecab.so share/aclocal
} | listed)
PARTS=$(
  part "$URL" "$archive" "\"strip\": 1, \"only\": [$only], \"without\": [$without]"
  part "$URL" "$archive" "\"strip\": 1, \"into\": \"LICENSES\", \"only\": [\"$top/LICENSE\"]"
)
MOVES='"LICENSES/LICENSE": "LICENSES/mysql"'
pack mysql "$VERSION" GPL-2.0-only

run="$WORK/test run mysql-$LINE"
bin="$run/mysql-$VERSION/bin"
socket="$run/s/my.sock"
rm -rf "$run"
mkdir -p "$run/s" "$run/tmp"
tar -xf "$OUT/mysql-$VERSION-arm64.tar.gz" -C "$run"
mv "$src" "$src.moved"
inspect "$run/mysql-$VERSION" "$run/files.txt" >/dev/null
cmp -s "$files" "$run/files.txt" || { echo "FAIL test: unpacked files differ"; exit 1; }
[ ${#socket} -lt 100 ] || { echo "FAIL test: socket path is ${#socket} bytes"; exit 1; }
if lsof -nP -iTCP:$TEST_PORT -sTCP:LISTEN >/dev/null; then
  echo "FAIL test: port $TEST_PORT is in use"
  exit 1
fi
step mysql-$LINE-test-init "$bin/mysqld" --no-defaults --initialize-insecure \
  --datadir="$run/data" --tmpdir="$run/tmp"
"$bin/mysqld" --no-defaults --datadir="$run/data" --port=$TEST_PORT --bind-address=127.0.0.1 \
  --socket="$socket" --mysqlx=OFF --pid-file="$run/s/mysqld.pid" --tmpdir="$run/tmp" \
  --secure-file-priv="$run/tmp" --log-error="$WORK/logs/mysql-$LINE-test.log" &
pid=$!
trap 'kill $pid 2>/dev/null' EXIT
admin() { "$bin/mysqladmin" --no-defaults --protocol=SOCKET --socket="$socket" --user=root "$@"; }
tcp() {
  program=$bin/$1
  shift
  "$program" --no-defaults --protocol=TCP --host=127.0.0.1 --port=$TEST_PORT --user=root "$@"
}
sql() { tcp mysql --batch --skip-column-names "$@"; }
tries=0
until admin ping >/dev/null 2>&1; do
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
tcp mysqldump --set-gtid-purged=OFF --default-character-set=utf8mb4 smoke >"$run/dump.sql"
tcp mysql smoke_copy <"$run/dump.sql"
copy=$(sql smoke_copy -e "$count")
[ "$copy" = "$first" ] || { echo "FAIL test: reloaded $copy"; exit 1; }
reported=$(sql -e "select version()")
admin shutdown
wait $pid 2>/dev/null || true
! kill -0 $pid 2>/dev/null || { echo "FAIL test: $pid still runs"; exit 1; }
trap - EXIT
rm -rf "$run" "$src.moved"
echo "ok   test (mysqld $reported: initialise, $first, mysqldump and reload, shutdown;" \
  "path with a space, unpacked source moved away)"
cat "$OUT/mysql-$VERSION.json"
