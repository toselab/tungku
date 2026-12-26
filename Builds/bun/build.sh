#!/bin/sh
VERSION=1.5.0
URL=https://github.com/oven-sh/bun/releases/download/bun-v$VERSION/bun-darwin-aarch64.zip
SHA256=f194c2c97c18cf3b1e55b5be86bcc6f31d8fb614e196da266986df44027e6e67
LICENCE_URL=https://raw.githubusercontent.com/oven-sh/bun/bun-v$VERSION/LICENSE.md
LICENCE_SHA256=16f24303cf09bbea532339982d76693e126fc8baa86238279419fa86926eb1ff

. "$(dirname "$0")/../common.sh"

release=$(fetch "$URL" "bun-$VERSION-darwin-aarch64.zip" "$SHA256")
licence=$(fetch "$LICENCE_URL" "bun-$VERSION-LICENSE.md" "$LICENCE_SHA256")
src=$WORK/src/bun
stage=$WORK/stage/bun-$VERSION
rm -rf "$src" "$stage"
mkdir -p "$src" "$stage/bin" "$stage/LICENSES"
unzip -q "$release" -d "$src"
cp "$src/bun-darwin-aarch64/bun" "$stage/bin/bun"
ln -s bun "$stage/bin/bunx"
cp "$licence" "$stage/LICENSES/bun"
program=$stage/bin/bun
[ "$(lipo -archs "$program")" = arm64 ] || { echo "FAIL not an arm64 program"; exit 1; }
bad=$(otool -L "$program" | tail -n +2 | awk '{print $1}' | grep -v -E '^(/usr/lib/|/System/Library/)' || true)
[ -z "$bad" ] || { echo "FAIL links $bad"; exit 1; }
codesign --verify --strict "$program" || { echo "FAIL signature"; exit 1; }
signer=$(codesign -dvv "$program" 2>&1 | awk -F= '$1 == "Authority" {print $2; exit}')
minos=$(vtool -show-build "$program" | awk '$1 == "minos" {print $2}')
cat >"$stage/BUILD-INFO.json" <<JSON
{"name": "bun", "version": "$VERSION", "source": "$URL", "sourceSha256": "$SHA256", "built": "by its maker", "signedBy": "$signer", "minos": "$minos"}
JSON
echo "ok   checked (arm64, system libraries only, signed by $signer, minos $minos)"
PARTS=$(
  part "$URL" "$release" '"strip": 1, "into": "bin", "only": ["bun-darwin-aarch64/bun"]'
  part "$LICENCE_URL" "$licence" '"into": "LICENSES", "name": "bun"'
)
LINKS='"bin/bunx": "bun"'
pack bun "$VERSION" "MIT and others, see LICENSES/bun"

run="$WORK/test run bun"
rm -rf "$run"
mkdir -p "$run/home"
tar -xf "$OUT/bun-$VERSION-arm64.tar.gz" -C "$run"
bin="$run/bun-$VERSION/bin"
said=$(HOME="$run/home" BUN_INSTALL_CACHE_DIR="$run/cache" DO_NOT_TRACK=1 "$bin/bun" -e 'console.log(Bun.version, process.arch)')
bunx=$(HOME="$run/home" BUN_INSTALL_CACHE_DIR="$run/cache" DO_NOT_TRACK=1 "$bin/bunx" --version)
rm -rf "$run"
[ "$said" = "$VERSION arm64" ] || { echo "FAIL test: bun says $said"; exit 1; }
[ "$bunx" = "$VERSION" ] || { echo "FAIL test: bunx says $bunx"; exit 1; }
echo "ok   test (bun $said and bunx answer from a path with a space)"
cat "$OUT/bun-$VERSION.json"
