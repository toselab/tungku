#!/bin/sh
VERSION=0.13.15
URL=https://github.com/astral-sh/uv/releases/download/$VERSION/uv-aarch64-apple-darwin.tar.gz
SHA256=fd5de59c5e2bb987ee79ecfc4176973a0ad0befa8a8833e2dbf09a17678a6c21
LICENCE_URL=https://raw.githubusercontent.com/astral-sh/uv/$VERSION
LICENCE_MIT_SHA256=1cc45f0d9906624c92d834f7890c75f1f6fc6e5216743a8a26cb089dd0ca72b3
LICENCE_APACHE_SHA256=c71d239df91726fc519c6eb72d318ec65820627232b2f796219e87dcf35d0ab4

. "$(dirname "$0")/../common.sh"

release=$(fetch "$URL" "uv-$VERSION-aarch64-apple-darwin.tar.gz" "$SHA256")
mit=$(fetch "$LICENCE_URL/LICENSE-MIT" "uv-$VERSION-LICENSE-MIT" "$LICENCE_MIT_SHA256")
apache=$(fetch "$LICENCE_URL/LICENSE-APACHE" "uv-$VERSION-LICENSE-APACHE" "$LICENCE_APACHE_SHA256")
stage=$WORK/stage/uv-$VERSION
rm -rf "$stage"
mkdir -p "$stage/bin" "$stage/LICENSES"
tar -xf "$release" -C "$stage/bin" --strip-components 1
cp "$mit" "$stage/LICENSES/uv-MIT"
cp "$apache" "$stage/LICENSES/uv-APACHE"
[ "$(ls "$stage/bin" | tr '\n' ' ')" = "uv uvx " ] || { echo "FAIL more files than bin/uv and bin/uvx"; exit 1; }
for program in "$stage/bin/uv" "$stage/bin/uvx"; do
  [ "$(lipo -archs "$program")" = arm64 ] || { echo "FAIL not an arm64 program: $program"; exit 1; }
  bad=$(otool -L "$program" | tail -n +2 | awk '{print $1}' | grep -v -E '^(/usr/lib/|/System/Library/)' || true)
  [ -z "$bad" ] || { echo "FAIL $program links $bad"; exit 1; }
  codesign --verify --strict "$program" || { echo "FAIL signature: $program"; exit 1; }
done
signer=$(codesign -dvv "$stage/bin/uv" 2>&1 | awk -F= '$1 == "Authority" {print $2; exit}')
[ "$(codesign -dvv "$stage/bin/uvx" 2>&1 | awk -F= '$1 == "Authority" {print $2; exit}')" = "$signer" ] ||
  { echo "FAIL uv and uvx have different signers"; exit 1; }
minos=$(vtool -show-build "$stage/bin/uv" | awk '$1 == "minos" {print $2}')
cat >"$stage/BUILD-INFO.json" <<JSON
{"name": "uv", "version": "$VERSION", "source": "$URL", "sourceSha256": "$SHA256", "built": "by its maker", "signedBy": "$signer", "minos": "$minos"}
JSON
echo "ok   checked (arm64, two programs, system libraries only, signed by $signer, minos $minos)"
PARTS=$(
  part "$URL" "$release" '"strip": 1, "into": "bin", "only": ["uv-aarch64-apple-darwin/uv", "uv-aarch64-apple-darwin/uvx"]'
  part "$LICENCE_URL/LICENSE-MIT" "$mit" '"into": "LICENSES", "name": "uv-MIT"'
  part "$LICENCE_URL/LICENSE-APACHE" "$apache" '"into": "LICENSES", "name": "uv-APACHE"'
)
pack uv "$VERSION" "MIT or Apache-2.0, see LICENSES"

run="$WORK/test run uv"
rm -rf "$run"
mkdir -p "$run/home"
tar -xf "$OUT/uv-$VERSION-arm64.tar.gz" -C "$run"
bin="$run/uv-$VERSION/bin"
said=$(HOME="$run/home" UV_CACHE_DIR="$run/cache" "$bin/uv" --version)
uvx=$(HOME="$run/home" UV_CACHE_DIR="$run/cache" "$bin/uvx" --version)
cache=$(HOME="$run/home" UV_CACHE_DIR="$run/cache" "$bin/uv" cache dir)
rm -rf "$run"
case "$said|$uvx|$cache" in
"uv $VERSION "*"|uvx $VERSION "*"|$run/cache") echo "ok   test ($said and uvx answer from a path with a space)" ;;
*) echo "FAIL test: uv says $said, uvx says $uvx, cache in $cache"; exit 1 ;;
esac
cat "$OUT/uv-$VERSION.json"
