#!/bin/sh
RELEASE=20261215
case ${1:-3.15} in
3.15) VERSION=3.15.3 SHA256=84b278fa787bc1df60ca98b94e717170ac663718e63e0babaa5777d152578646 ;;
3.14) VERSION=3.14.11 SHA256=31560ea435133f1f81691492e56a84471e618ce242a835eb87e24c79c57c993c ;;
3.13) VERSION=3.13.18 SHA256=d48c41b0e03bb060c3a87e18b00e4b1947671fb0286fa6c9066e1637f40c82c8 ;;
3.12) VERSION=3.12.16 SHA256=608715a9847420a9928bdf8d2fb8138b85fdd688880a5f957c25513160597255 ;;
*) echo "usage: build.sh [3.15|3.14|3.13|3.12]"; exit 2 ;;
esac
LINE=${VERSION%.*}
FILE=cpython-$VERSION+$RELEASE-aarch64-apple-darwin-install_only_stripped.tar.gz
URL=https://github.com/astral-sh/python-build-standalone/releases/download/$RELEASE/$FILE
LICENCE_URL=https://raw.githubusercontent.com/astral-sh/python-build-standalone/$RELEASE
LIBRARY_LICENCES="
openssl-3:7d5450cb2d142651b8afa315b5f238efc805dad827d91ba367d8516bc9d49e7a
sqlite:38bef3d28b24f145ea293bd3b6eb4b20396982abc8303128fb493986ea5bc719
tcl:c0a69a2bfd757361ec7e6143973b103c90409316b49e9c88db26ad6388e79f16
bzip2:1f38bbc7caacafd65169276d759c0d88c991b753b643ce35d0e45ea1971dd441
expat:122f2c27000472a201d337b9b31f7eb2b52d091b02857061a8880371612d9534
libffi:deaf3a42effb551a5b140fa9afefed183a27f1341c6d1bf430d106a5e6931fc0
mpdecimal:669512af7219f58be03a398766d7c9da11a3b3df9d3f05cb74c5ceca25c8da3b
libuuid:122ee1f7e258f2c3c0e538a75c037684f420454bf3850ddc74ce750bbf5fe86b
liblzma:9a4062de0a2c388a98cf35a35d348b62fa97c838a71c3c28ee1a2d7d0a565b02
zstd:7055266497633c9025b777c78eb7235af13922117480ed5c674677adc381c9d8"
BUILD=2

. "$(dirname "$0")/../common.sh"

release=$(fetch "$URL" "$FILE" "$SHA256")
src=$WORK/src/python-$LINE
stage=$WORK/stage/python-$VERSION
rm -rf "$src" "$stage"
mkdir -p "$src"
tar -xf "$release" -C "$src"
mv "$src/python" "$stage"
mkdir -p "$stage/LICENSES"
cp "$stage/lib/python$LINE/LICENSE.txt" "$stage/LICENSES/python"
for pin in $LIBRARY_LICENCES; do
  library=${pin%:*}
  [ "$library" != zstd ] || ls "$stage/lib/python$LINE/lib-dynload" | grep -q '^_zstd' || continue
  text=$(fetch "$LICENCE_URL/LICENSE.$library.txt" "python-build-standalone-$RELEASE-LICENSE.$library.txt" "${pin#*:}")
  cp "$text" "$stage/LICENSES/$library"
done
cat >"$stage/lib/python$LINE/EXTERNALLY-MANAGED" <<'TEXT'
[externally-managed]
Error=This Python is replaced at every update, so packages are not installed into it. Make a virtual environment in your project: python3 -m venv .venv, then .venv/bin/pip install <package>. Or use uv.
TEXT
sed -i '' -E 's|/[^" ]*/tools/llvm/bin/llvm-ar|ar|' "$stage/lib/python$LINE"/_sysconfig*__darwin_darwin.* \
  "$stage/lib/python$LINE/config-$LINE-darwin/Makefile"
bad=$(for command in "$stage"/bin/*; do sed -n '1{/^#!/p;q;}' "$command"; done | grep -v -x '#!/bin/sh' || true)
[ -z "$bad" ] || { echo "FAIL a command in bin starts with $bad"; exit 1; }
if grep -r -q -F "$WORK" "$stage"; then echo "FAIL the build folder's path is in the archive"; exit 1; fi
programs=$(find "$stage" -type f -exec file {} + |
  awk -F': +' '/: +Mach-O .*(executable|shared library|bundle)/ {print $1}')
echo "$programs" | grep -q -x "$stage/bin/python$LINE" || { echo "FAIL no bin/python$LINE"; exit 1; }
echo "$programs" | while read -r program; do
  lipo -archs "$program" | grep -q -w arm64 || { echo "FAIL not an arm64 program: $program"; exit 1; }
  own=$(otool -D "$program" | tail -n +2)
  for library in $(otool -L "$program" | awk '/^\t/ {print $1}' | grep -v -E '^(/usr/lib/|/System/Library/)'); do
    case $library in
    "$own") ;;
    @rpath/*) echo "$programs" | grep -q -F "/${library#@rpath/}" || { echo "FAIL $program links $library, not in the archive"; exit 1; } ;;
    *) echo "FAIL $program links $library"; exit 1 ;;
    esac
  done
  bad=$(otool -l "$program" | awk '$1 == "cmd" {rpath = $2 == "LC_RPATH"} rpath && $1 == "path" {print $2}' |
    grep -v -E '^@(loader_path|executable_path)/' || true)
  [ -z "$bad" ] || { echo "FAIL $program looks for libraries in $bad"; exit 1; }
  codesign --verify --strict "$program" || { echo "FAIL signature: $program"; exit 1; }
done
signer=$(echo "$programs" | while read -r program; do
  codesign -dvv "$program" 2>&1 | awk -F= '$1 == "Authority" {print $2; exit}'
done | sort -u)
signer=${signer:-nobody (ad hoc)}
minos=$(vtool -show-build "$stage/bin/python$LINE" | awk '$1 == "minos" {print $2}')
cat >"$stage/BUILD-INFO.json" <<JSON
{"name": "python", "version": "$VERSION", "source": "$URL", "sourceSha256": "$SHA256", "built": "by Astral (python-build-standalone)", "changed": "EXTERNALLY-MANAGED added: pip installs into environments only; the archiver in the recorded build values is ar, not a program of the maker's build machine", "signedBy": "$signer", "minos": "$minos"}
JSON
echo "ok   checked ($(echo "$programs" | wc -l | tr -d ' ') programs, arm64, system and own libraries only, signed by $signer, minos $minos)"
pack python "$VERSION" PSF-2.0

run="$WORK/test run python-$LINE"
rm -rf "$run"
mkdir -p "$run/home" "$run/ext"
tar -xf "$OUT/python-$VERSION-arm64.tar.gz" -C "$run"
home="$run/python-$VERSION"
python="$home/bin/python3"
export HOME="$run/home" PIP_NO_INDEX=1 PIP_DISABLE_PIP_VERSION_CHECK=1 PIP_CACHE_DIR="$run/cache"
said=$("$python" -c 'import sys, ssl, sqlite3, zlib, ctypes; print(sys.version.split()[0], sys.prefix)')
[ "$said" = "$VERSION $home" ] || { echo "FAIL test: python says $said"; exit 1; }
include=$("$python" -c 'import sysconfig; print(sysconfig.get_path("include"))')
suffix=$("$home/bin/python3-config" --extension-suffix)
archiver=$("$python" -c 'import sysconfig; print(sysconfig.get_config_var("AR"))')
[ "$archiver" = ar ] || { echo "FAIL test: packages would archive with $archiver"; exit 1; }
[ "$include" = "$home/include/python$LINE" ] || { echo "FAIL test: the headers are looked for in $include"; exit 1; }
step python-$LINE-venv "$python" -m venv "$run/venv"
venv=$("$run/venv/bin/python" -c 'import sys; print(sys.prefix, sys.base_prefix)')
[ "$venv" = "$run/venv $home" ] || { echo "FAIL test: the environment's python says $venv"; exit 1; }
"$run/venv/bin/pip" --version | grep -q -F "$run/venv/" || { echo "FAIL test: the environment's pip is not its own"; exit 1; }
refused=$("$python" -m pip install anything 2>&1) && { echo "FAIL test: pip installs into the archive's Python"; exit 1; }
echo "$refused" | grep -q -F "This Python is replaced at every update" || { echo "FAIL test: pip says $refused"; exit 1; }
cat >"$run/ext/hello.c" <<'C'
#include <Python.h>
static PyObject *hello(PyObject *self, PyObject *args) { return PyUnicode_FromString("hello from C"); }
static PyMethodDef methods[] = {{"hello", hello, METH_NOARGS, NULL}, {NULL, NULL, 0, NULL}};
static struct PyModuleDef module = {PyModuleDef_HEAD_INIT, "hello", NULL, -1, methods};
PyMODINIT_FUNC PyInit_hello(void) { return PyModule_Create(&module); }
C
step python-$LINE-extension cc -bundle -undefined dynamic_lookup -I"$include" -o "$run/ext/hello$suffix" "$run/ext/hello.c"
extension=$(PYTHONPATH="$run/ext" "$python" -c 'import hello; print(hello.hello())')
rm -rf "$run"
[ "$extension" = "hello from C" ] || { echo "FAIL test: the extension says $extension"; exit 1; }
echo "ok   test (python imports ssl, sqlite3, zlib and ctypes, makes an environment with pip offline, refuses pip outside one and loads a C extension built here, from a path with a space)"
cat "$OUT/python-$VERSION.json"
