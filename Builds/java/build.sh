#!/bin/sh
VERSION=25.0.5.1
BUILD=2
URL=https://github.com/adoptium/temurin25-binaries/releases/download/jdk-$VERSION%2B$BUILD/OpenJDK25U-jdk_aarch64_mac_hotspot_${VERSION}_$BUILD.tar.gz
SHA256=248353ea41be39d5d2c1c67c7ce0ae4d1668966aacd0c5308464bc1be42f677b

. "$(dirname "$0")/../common.sh"

release=$(fetch "$URL" "OpenJDK25U-jdk_aarch64_mac_hotspot_${VERSION}_$BUILD.tar.gz" "$SHA256")
src=$WORK/src/java
stage=$WORK/stage/java-$VERSION
rm -rf "$src" "$stage"
mkdir -p "$src"
tar -xf "$release" -C "$src"
codesign --verify --deep --strict "$src/jdk-$VERSION+$BUILD" || { echo "FAIL signature of the whole JDK"; exit 1; }
mv "$src/jdk-$VERSION+$BUILD/Contents/Home" "$stage"
mkdir -p "$stage/LICENSES"
cp "$stage/legal/java.base/LICENSE" "$stage/LICENSES/java"
programs=$(find "$stage" -type f -exec file {} + |
  awk -F': +' '/: +Mach-O .*(executable|shared library|bundle)/ {print $1}')
echo "$programs" | grep -q -x "$stage/bin/java" || { echo "FAIL no bin/java"; exit 1; }
echo "$programs" | while read -r program; do
  lipo -archs "$program" | grep -q -w arm64 || { echo "FAIL not an arm64 program: $program"; exit 1; }
  for library in $(otool -L "$program" | awk '/^\t/ {print $1}' | grep -v -E '^(/usr/lib/|/System/Library/)'); do
    case $library in
    @rpath/*) echo "$programs" | grep -q -F "/${library#@rpath/}" || { echo "FAIL $program links $library, not in the archive"; exit 1; } ;;
    *) echo "FAIL $program links $library"; exit 1 ;;
    esac
  done
  bad=$(otool -l "$program" | awk '$1 == "cmd" {rpath = $2 == "LC_RPATH"} rpath && $1 == "path" {print $2}' |
    grep -v '^@loader_path' || true)
  [ -z "$bad" ] || { echo "FAIL $program looks for libraries in $bad"; exit 1; }
  codesign --verify --strict "$program" || { echo "FAIL signature: $program"; exit 1; }
done
signer=$(echo "$programs" | while read -r program; do
  codesign -dvv "$program" 2>&1 | awk -F= '$1 == "Authority" {print $2; exit}'
done | sort -u)
minos=$(vtool -show-build "$stage/bin/java" | awk '$1 == "minos" {print $2}')
cat >"$stage/BUILD-INFO.json" <<JSON
{"name": "java", "version": "$VERSION", "source": "$URL", "sourceSha256": "$SHA256", "built": "by its maker", "signedBy": "$signer", "minos": "$minos"}
JSON
echo "ok   checked ($(echo "$programs" | wc -l | tr -d ' ') programs, arm64, system and own libraries only, signed by $signer, minos $minos)"
home=jdk-$VERSION+$BUILD/Contents/Home
PARTS=$(
  part "$URL" "$release" "\"strip\": 3, \"only\": [\"$home\"]"
  part "$URL" "$release" "\"strip\": 5, \"into\": \"LICENSES\", \"only\": [\"$home/legal/java.base/LICENSE\"]"
)
MOVES='"LICENSES/LICENSE": "LICENSES/java"'
pack java "$VERSION" "GPL-2.0 with Classpath exception, see legal/"

run="$WORK/test run java"
rm -rf "$run"
mkdir -p "$run/home"
tar -xf "$OUT/java-$VERSION-arm64.tar.gz" -C "$run"
home="$run/java-$VERSION"
printf 'class Hello {\n  public static void main(String[] args) {\n    System.out.println(Runtime.version() + " " + System.getProperty("java.home"));\n  }\n}\n' >"$run/Hello.java"
said=$(HOME="$run/home" "$home/bin/java" "$run/Hello.java")
javac=$(HOME="$run/home" "$home/bin/javac" -version)
rm -rf "$run"
[ "$said" = "$VERSION+$BUILD-LTS $home" ] || { echo "FAIL test: the program says $said"; exit 1; }
[ "$javac" = "javac $VERSION" ] || { echo "FAIL test: javac says $javac"; exit 1; }
echo "ok   test (java compiles and runs a source file, from a path with a space)"
cat "$OUT/java-$VERSION.json"
