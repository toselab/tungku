#!/bin/sh
VERSION=2.9.9
URL=https://github.com/denoland/deno/releases/download/v$VERSION/deno-aarch64-apple-darwin.zip
SHA256=09a92f9c78ae8f6215631156dd5585f038aa81f9e20d185d6f8a7dcfe925e17f
LICENCE_URL=https://raw.githubusercontent.com/denoland/deno/v$VERSION/LICENSE.md
LICENCE_SHA256=f62497fffecc0852960c8d3e6934b9db86d16396e9b604072e923892cae3a588

. "$(dirname "$0")/../common.sh"

release=$(fetch "$URL" "deno-$VERSION-aarch64-apple-darwin.zip" "$SHA256")
licence=$(fetch "$LICENCE_URL" "deno-$VERSION-LICENSE.md" "$LICENCE_SHA256")
stage=$WORK/stage/deno-$VERSION
rm -rf "$stage"
mkdir -p "$stage/bin" "$stage/LICENSES"
unzip -q "$release" deno -d "$stage/bin"
cp "$licence" "$stage/LICENSES/deno"
program=$stage/bin/deno
[ "$(lipo -archs "$program")" = arm64 ] || { echo "FAIL not an arm64 program"; exit 1; }
bad=$(otool -L "$program" | tail -n +2 | awk '{print $1}' | grep -v -E '^(/usr/lib/|/System/Library/)' || true)
[ -z "$bad" ] || { echo "FAIL links $bad"; exit 1; }
codesign --verify --strict "$program" || { echo "FAIL signature"; exit 1; }
signer=$(codesign -dvv "$program" 2>&1 | awk -F= '$1 == "Authority" {print $2; exit}')
minos=$(vtool -show-build "$program" | awk '$1 == "minos" {print $2}')
cat >"$stage/BUILD-INFO.json" <<JSON
{"name": "deno", "version": "$VERSION", "source": "$URL", "sourceSha256": "$SHA256", "built": "by its maker", "signedBy": "$signer", "minos": "$minos"}
JSON
echo "ok   checked (arm64, system libraries only, signed by $signer, minos $minos)"
PARTS=$(
  part "$URL" "$release" '"into": "bin", "only": ["deno"]'
  part "$LICENCE_URL" "$licence" '"into": "LICENSES", "name": "deno"'
)
pack deno "$VERSION" MIT

run="$WORK/test run deno"
rm -rf "$run"
mkdir -p "$run/home"
tar -xf "$OUT/deno-$VERSION-arm64.tar.gz" -C "$run"
said=$(cd "$run" && HOME="$run/home" DENO_DIR="$run/cache" DENO_NO_UPDATE_CHECK=1 \
  "$run/deno-$VERSION/bin/deno" eval --no-config 'console.log(Deno.version.deno, Deno.build.arch)')
rm -rf "$run"
[ "$said" = "$VERSION aarch64" ] || { echo "FAIL test: deno says $said"; exit 1; }
echo "ok   test (deno $said answers from a path with a space)"
cat "$OUT/deno-$VERSION.json"
