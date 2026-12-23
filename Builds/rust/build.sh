#!/bin/sh
VERSION=1.100.1
URL=https://static.rust-lang.org/dist/2026-11-27/rust-$VERSION-aarch64-apple-darwin.tar.xz
SHA256=d3ef86b9c27587497485824d8d485146c6759041c6f343e81f962213b3ea6752
COMPONENTS=rustc,cargo,rust-std-aarch64-apple-darwin,rustfmt-preview,clippy-preview
BUILD=3

. "$(dirname "$0")/../common.sh"

release=$(fetch "$URL" "rust-$VERSION-aarch64-apple-darwin.tar.xz" "$SHA256")
src=$WORK/src/rust
stage=$WORK/stage/rust-$VERSION
rm -rf "$src" "$stage"
mkdir -p "$src"
tar -xf "$release" -C "$src" --strip-components 1 --exclude 'rust-docs*' --exclude rust-analyzer-preview
step rust-install /bin/sh "$src/install.sh" --prefix="$stage" --components=$COMPONENTS
left_out=$(grep -v -x -e "$(echo "$COMPONENTS" | tr ',' '\n')" "$src/components" | tr '\n' ' ')
rm "$stage/lib/rustlib/install.log" "$stage/lib/rustlib/uninstall.sh" "$stage/lib/rustlib"/manifest-* \
  "$stage/lib/rustlib/components" "$stage/lib/rustlib/rust-installer-version"
if grep -r -q -F "$WORK" "$stage"; then echo "FAIL the build folder's path is in the archive"; exit 1; fi
mkdir -p "$stage/LICENSES"
cp "$src/COPYRIGHT" "$src/LICENSE-MIT" "$src/LICENSE-APACHE" "$stage/LICENSES/"
programs=$(find "$stage" -type f -exec file {} + |
  awk -F': +' '/: +Mach-O .*(executable|shared library|bundle)/ {print $1}')
echo "$programs" | grep -q -x "$stage/bin/rustc" || { echo "FAIL no bin/rustc"; exit 1; }
echo "$programs" | while read -r program; do
  lipo -archs "$program" | grep -q -w arm64 || { echo "FAIL not an arm64 program: $program"; exit 1; }
  for library in $(otool -L "$program" | awk '/^\t/ {print $1}' | grep -v -E '^(/usr/lib/|/System/Library/)'); do
    case $library in
    @rpath/*) echo "$programs" | grep -q -F "/${library#@rpath/}" || { echo "FAIL $program links $library, not in the archive"; exit 1; } ;;
    *) echo "FAIL $program links $library"; exit 1 ;;
    esac
  done
  bad=$(otool -l "$program" | awk '$1 == "cmd" {rpath = $2 == "LC_RPATH"} rpath && $1 == "path" {print $2}' |
    grep -v -E '^(@loader_path|/Users/runner/work/rust/rust/build/)' || true)
  [ -z "$bad" ] || { echo "FAIL $program looks for libraries in $bad"; exit 1; }
  codesign --verify --strict "$program" || { echo "FAIL signature: $program"; exit 1; }
done
signer=$(echo "$programs" | while read -r program; do
  codesign -dvv "$program" 2>&1 | awk -F= '$1 == "Authority" {print $2; exit}'
done | sort -u)
signer=${signer:-nobody (ad hoc)}
minos=$(vtool -show-build "$stage/bin/rustc" | awk '$1 == "minos" {print $2}')
cat >"$stage/BUILD-INFO.json" <<JSON
{"name": "rust", "version": "$VERSION", "source": "$URL", "sourceSha256": "$SHA256", "built": "by its maker", "changed": "no file is changed; installed from the maker's archive: $COMPONENTS; left out: ${left_out% }; removed after the maker's installer ran: its own records in lib/rustlib (install.log, uninstall.sh, manifest-*, components, rust-installer-version)", "signedBy": "$signer", "minos": "$minos"}
JSON
echo "ok   checked ($(echo "$programs" | wc -l | tr -d ' ') programs, arm64, system and own libraries only, signed by $signer, minos $minos)"
top=rust-$VERSION-aarch64-apple-darwin
PARTS=$(
  part "$URL" "$release" "\"strip\": 2, \"without\": [\"*/manifest.in\", \"*/self-contained\"], \"only\": [$(
    echo "$COMPONENTS" | tr ',' '\n' | sed "s|.*|\"$top/&\"|" | paste -sd, -
  )]"
  part "$URL" "$release" "\"strip\": 1, \"into\": \"LICENSES\", \"only\": [\"$top/COPYRIGHT\", \"$top/LICENSE-MIT\", \"$top/LICENSE-APACHE\"]"
)
pack rust "$VERSION" "MIT or Apache-2.0, see LICENSES"

run="$WORK/test run rust"
rm -rf "$run"
mkdir -p "$run/home"
tar -xf "$OUT/rust-$VERSION-arm64.tar.gz" -C "$run"
bin="$run/rust-$VERSION/bin"
sysroot=$("$bin/rustc" --print sysroot)
(cd "$run" && HOME="$run/home" CARGO_HOME="$run/cargo" PATH="$bin:$PATH" "$bin/cargo" new --quiet --offline --vcs none hello)
cargo=$(HOME="$run/home" CARGO_HOME="$run/cargo" PATH="$bin:$PATH" "$bin/cargo" run --quiet --offline \
  --manifest-path "$run/hello/Cargo.toml")
"$bin/rustc" -o "$run/hello/direct" "$run/hello/src/main.rs"
rustc=$("$run/hello/direct")
rm -rf "$run"
[ "$sysroot" = "$run/rust-$VERSION" ] || { echo "FAIL test: rustc looks for its libraries in $sysroot"; exit 1; }
[ "$cargo|$rustc" = "Hello, world!|Hello, world!" ] || { echo "FAIL test: the programs say $cargo and $rustc"; exit 1; }
echo "ok   test (cargo and rustc compile and run a program offline, from a path with a space)"
cat "$OUT/rust-$VERSION.json"
