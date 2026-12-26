#!/bin/sh
BUILD=1
case ${1:-9.0} in
9.0) VERSION=9.0.9 BUILD=2 SHA256=7d56e21e2f1bc5557baac54baeb77ee43886f4201dff68a7f202178b67145a7c ;;
8.0) VERSION=8.0.40 SHA256=fce61aed3543cbd0cf1578130742b2df21d384bc7ceae3a310f2109c716bf015 ;;
7.0) VERSION=7.0.50 SHA256=1f1b71e1d8b288de8d854ca38f7a176d1d024dfb1fffe2015e11857232599097 ;;
*) echo "usage: build.sh [9.0|8.0|7.0]"; exit 2 ;;
esac
LINE=${VERSION%.*}
URL=https://fastdl.mongodb.org/osx/mongodb-macos-arm64-$VERSION.tgz
SHELL_VERSION=2.14.4
SHELL_URL=https://github.com/mongodb-js/mongosh/releases/download/v$SHELL_VERSION/mongosh-$SHELL_VERSION-darwin-arm64.zip
SHELL_SHA256=6da40b1799e4879eecfe32f430ec6e8076c1397860ccb6c7c636d0cf4da4b59e
TOOLS_VERSION=100.20.1
TOOLS_URL=https://fastdl.mongodb.org/tools/db/mongodb-database-tools-macos-arm64-$TOOLS_VERSION.zip
TOOLS_SHA256=2d49b4bd58477ce7ffbad2c4d1a686f2befa3ce27e8c7cf8fcd2869d8f73063a
TEST_PORT=16704

. "$(dirname "$0")/../common.sh"

release=$(fetch "$URL" "mongodb-macos-arm64-$VERSION.tgz" "$SHA256")
shell=$(fetch "$SHELL_URL" "mongosh-$SHELL_VERSION-darwin-arm64.zip" "$SHELL_SHA256")
tools_archive=$(fetch "$TOOLS_URL" "mongodb-database-tools-macos-arm64-$TOOLS_VERSION.zip" "$TOOLS_SHA256")
src=$WORK/src/mongodb-$LINE
stage=$WORK/stage/mongodb-$VERSION
rm -rf "$src" "$stage"
mkdir -p "$src/server" "$src/shell" "$src/tools" "$stage/bin" "$stage/LICENSES"
tar -xf "$release" -C "$src/server" --strip-components 1
unzip -q "$shell" -d "$src/shell"
unzip -q "$tools_archive" -d "$src/tools"
tools=$src/tools/mongodb-database-tools-macos-arm64-$TOOLS_VERSION
cp "$src/server/bin/mongod" "$src/shell/mongosh-$SHELL_VERSION-darwin-arm64/bin/mongosh" \
  "$tools/bin/mongodump" "$tools/bin/mongorestore" "$stage/bin/"
cp "$tools/LICENSE.md" "$stage/LICENSES/mongodb-database-tools"
cp "$tools/THIRD-PARTY-NOTICES" "$stage/LICENSES/mongodb-database-tools-THIRD-PARTY-NOTICES"
cp "$src/server/LICENSE-Community.txt" "$stage/LICENSES/mongodb"
cp "$src/server/MPL-2" "$stage/LICENSES/mongodb-MPL-2"
cp "$src/server/THIRD-PARTY-NOTICES" "$stage/LICENSES/mongodb-THIRD-PARTY-NOTICES"
cp "$src/shell/mongosh-$SHELL_VERSION-darwin-arm64/LICENSE-mongosh" "$stage/LICENSES/mongosh"
cp "$src/shell/mongosh-$SHELL_VERSION-darwin-arm64/THIRD_PARTY_NOTICES" "$stage/LICENSES/mongosh-THIRD_PARTY_NOTICES"
signer=
for program in "$stage/bin/mongod" "$stage/bin/mongosh" "$stage/bin/mongodump" "$stage/bin/mongorestore"; do
  [ "$(lipo -archs "$program")" = arm64 ] || { echo "FAIL not an arm64 program: $program"; exit 1; }
  bad=$(otool -L "$program" | tail -n +2 | awk '{print $1}' | grep -v -E '^(/usr/lib/|/System/Library/)' || true)
  [ -z "$bad" ] || { echo "FAIL $program links $bad"; exit 1; }
  codesign --verify --strict "$program" || { echo "FAIL signature: $program"; exit 1; }
  its=$(codesign -dvv "$program" 2>&1 | awk -F= '$1 == "Authority" {print $2; exit}')
  [ -z "$signer" ] || [ "$its" = "$signer" ] || { echo "FAIL two signers: $signer, $its"; exit 1; }
  signer=$its
done
signer=${signer:-not signed}
minos=$(vtool -show-build "$stage/bin/mongod" | awk '$1 == "minos" {print $2}')
cat >"$stage/BUILD-INFO.json" <<JSON
{"name": "mongodb", "version": "$VERSION", "source": "$URL", "sourceSha256": "$SHA256", "shellVersion": "$SHELL_VERSION", "shellSource": "$SHELL_URL", "shellSourceSha256": "$SHELL_SHA256", "toolsVersion": "$TOOLS_VERSION", "toolsSource": "$TOOLS_URL", "toolsSourceSha256": "$TOOLS_SHA256", "built": "by its maker", "signedBy": "$signer", "minos": "$minos"}
JSON
echo "ok   checked (mongod, mongosh, mongodump and mongorestore: arm64, system libraries only, signed by: $signer, minos $minos)"
server_top=$(tar -tf "$release" | sed -n '1s|/.*||p')
shell_top=mongosh-$SHELL_VERSION-darwin-arm64
tools_top=mongodb-database-tools-macos-arm64-$TOOLS_VERSION
PARTS=$(
  part "$URL" "$release" "\"strip\": 1, \"only\": [\"$server_top/bin/mongod\", \"$server_top/LICENSE-Community.txt\", \"$server_top/MPL-2\", \"$server_top/THIRD-PARTY-NOTICES\"]"
  part "$SHELL_URL" "$shell" "\"strip\": 1, \"only\": [\"$shell_top/bin/mongosh\", \"$shell_top/LICENSE-mongosh\", \"$shell_top/THIRD_PARTY_NOTICES\"]"
  part "$TOOLS_URL" "$tools_archive" "\"strip\": 1, \"only\": [\"$tools_top/bin/mongodump\", \"$tools_top/bin/mongorestore\"]"
  part "$TOOLS_URL" "$tools_archive" "\"strip\": 1, \"into\": \"LICENSES\", \"only\": [\"$tools_top/LICENSE.md\", \"$tools_top/THIRD-PARTY-NOTICES\"]"
)
MOVES='"LICENSE-Community.txt": "LICENSES/mongodb", "MPL-2": "LICENSES/mongodb-MPL-2", "THIRD-PARTY-NOTICES": "LICENSES/mongodb-THIRD-PARTY-NOTICES", "LICENSE-mongosh": "LICENSES/mongosh", "THIRD_PARTY_NOTICES": "LICENSES/mongosh-THIRD_PARTY_NOTICES", "LICENSES/LICENSE.md": "LICENSES/mongodb-database-tools", "LICENSES/THIRD-PARTY-NOTICES": "LICENSES/mongodb-database-tools-THIRD-PARTY-NOTICES"'
pack mongodb "$VERSION" "SSPL-1.0 (mongod), Apache-2.0 (mongosh, mongodump, mongorestore)"

run="$WORK/test run mongodb-$LINE"
rm -rf "$run"
mkdir -p "$run/data" "$run/home/.mongodb/mongosh"
tar -xf "$OUT/mongodb-$VERSION-arm64.tar.gz" -C "$run"
echo '{"enableTelemetry":false}' >"$run/home/.mongodb/mongosh/config"
if lsof -nP -iTCP:$TEST_PORT -sTCP:LISTEN >/dev/null; then
  echo "FAIL test: port $TEST_PORT is in use"
  exit 1
fi
"$run/mongodb-$VERSION/bin/mongod" --bind_ip 127.0.0.1 --port $TEST_PORT --dbpath "$run/data" --nounixsocket \
  >"$WORK/logs/mongodb-$LINE-test.log" 2>&1 &
pid=$!
trap 'kill $pid 2>/dev/null' EXIT
tries=0
until /usr/bin/nc -z 127.0.0.1 $TEST_PORT 2>/dev/null; do
  tries=$((tries + 1))
  [ $tries -lt 100 ] || { echo "FAIL test: no listener"; exit 1; }
  sleep 0.1
done
said=$(HOME="$run/home" "$run/mongodb-$VERSION/bin/mongosh" --quiet --host 127.0.0.1 --port $TEST_PORT \
  --eval 'db.runCommand({ping: 1}).ok + " " + db.version()')
[ "$said" = "1 $VERSION" ] || { echo "FAIL test: mongosh says $said"; exit 1; }
ask() {
  HOME="$run/home" "$run/mongodb-$VERSION/bin/mongosh" --quiet --host 127.0.0.1 --port $TEST_PORT --eval "$1"
}
ask 'db.getSiblingDB("shop").items.insertOne({name: "kept"}).acknowledged' >/dev/null
"$run/mongodb-$VERSION/bin/mongodump" --quiet --host 127.0.0.1 --port $TEST_PORT --db=shop --gzip \
  --archive="$run/shop.archive.gz" || { echo "FAIL test: mongodump"; exit 1; }
ask 'db.getSiblingDB("shop").dropDatabase().ok' >/dev/null
"$run/mongodb-$VERSION/bin/mongorestore" --quiet --host 127.0.0.1 --port $TEST_PORT --gzip \
  --archive="$run/shop.archive.gz" --nsInclude='shop.*' --drop || { echo "FAIL test: mongorestore"; exit 1; }
said=$(ask 'db.getSiblingDB("shop").items.findOne().name')
[ "$said" = kept ] || { echo "FAIL test: after the restore mongosh says $said"; exit 1; }
listening=$(lsof -nP -a -p $pid -iTCP -sTCP:LISTEN | awk 'NR > 1 {print $9}' | sort -u | tr '\n' ' ')
[ "$listening" = "127.0.0.1:$TEST_PORT " ] || { echo "FAIL test: listens on $listening"; exit 1; }
kill $pid
wait $pid 2>/dev/null || true
trap - EXIT
if lsof -nP -iTCP:$TEST_PORT -sTCP:LISTEN >/dev/null; then
  echo "FAIL test: port $TEST_PORT is still in use"
  exit 1
fi
rm -rf "$run"
echo "ok   test (a ping through the packed mongosh answers on 127.0.0.1 only, a database is dumped, dropped and restored, from a path with a space; port free after the stop)"
cat "$OUT/mongodb-$VERSION.json"
