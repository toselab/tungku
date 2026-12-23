#!/bin/sh
VERSION=1.27.5
URL=https://go.dev/dl/go$VERSION.darwin-arm64.tar.gz
SHA256=fc3e42ad253316ca380b8c79650e5949a2070035240bcba14020400eef19d2b0

. "$(dirname "$0")/../common.sh"

release=$(fetch "$URL" "go$VERSION.darwin-arm64.tar.gz" "$SHA256")
src=$WORK/src/go
stage=$WORK/stage/go-$VERSION
rm -rf "$src" "$stage"
mkdir -p "$src"
tar -xf "$release" -C "$src"
mv "$src/go" "$stage"
mkdir -p "$stage/LICENSES"
cp "$stage/LICENSE" "$stage/LICENSES/go"
programs=$(find "$stage" -type f -exec file {} + |
  awk -F': +' '/: +Mach-O .*(executable|shared library|bundle)/ {print $1}')
echo "$programs" | grep -q -x "$stage/bin/go" || { echo "FAIL no bin/go"; exit 1; }
echo "$programs" | while read -r program; do
  lipo -archs "$program" | grep -q -w arm64 || { echo "FAIL not an arm64 program: $program"; exit 1; }
  bad=$(otool -L "$program" | awk '/^\t/ {print $1}' | grep -v -E '^(/usr/lib/|/System/Library/)' || true)
  [ -z "$bad" ] || { echo "FAIL $program links $bad"; exit 1; }
  codesign --verify --strict "$program" || { echo "FAIL signature: $program"; exit 1; }
done
signer=$(echo "$programs" | while read -r program; do
  codesign -dvv "$program" 2>&1 | awk -F= '$1 == "Authority" {print $2; exit}'
done | sort -u)
minos=$(vtool -show-build "$stage/bin/go" | awk '$1 == "minos" {print $2}')
cat >"$stage/BUILD-INFO.json" <<JSON
{"name": "go", "version": "$VERSION", "source": "$URL", "sourceSha256": "$SHA256", "built": "by its maker", "signedBy": "$signer", "minos": "$minos"}
JSON
echo "ok   checked ($(echo "$programs" | wc -l | tr -d ' ') programs, arm64, system libraries only, signed by $signer, minos $minos)"
PARTS=$(
  part "$URL" "$release" '"strip": 1'
  part "$URL" "$release" '"strip": 1, "into": "LICENSES", "only": ["go/LICENSE"]'
)
MOVES='"LICENSES/LICENSE": "LICENSES/go"'
pack go "$VERSION" BSD-3-Clause

run="$WORK/test run go"
rm -rf "$run"
mkdir -p "$run/home" "$run/hello"
tar -xf "$OUT/go-$VERSION-arm64.tar.gz" -C "$run"
bin="$run/go-$VERSION/bin"
printf 'package main\n\nimport (\n\t"fmt"\n\t"runtime"\n)\n\nfunc main() { fmt.Println("hello from", runtime.Version(), runtime.GOROOT()) }\n' >"$run/hello/main.go"
said=$(cd "$run/hello" && HOME="$run/home" GOCACHE="$run/cache" GOPATH="$run/gopath" GOENV=off \
  GOTOOLCHAIN=local GOPROXY=off "$bin/go" run main.go)
unformatted=$("$bin/gofmt" -l "$run/hello")
rm -rf "$run"
[ "$said" = "hello from go$VERSION $run/go-$VERSION" ] || { echo "FAIL test: the program says $said"; exit 1; }
[ -z "$unformatted" ] || { echo "FAIL test: gofmt lists $unformatted"; exit 1; }
echo "ok   test (go compiles and runs a program and gofmt reads it, from a path with a space)"
cat "$OUT/go-$VERSION.json"
