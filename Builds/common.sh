set -eu

ROOT=$(cd "$(dirname "$0")" && pwd)
while [ ! -f "$ROOT/Builds/common.sh" ]; do ROOT=$(dirname "$ROOT"); done
WORK=${BUILDS_WORK:-$ROOT/.work/builds}
OUT=$WORK/out
DEPS=$WORK/deps
if [ "${CLEAN_ENV:-}" != 1 ]; then
  mkdir -p "$WORK/home"
  exec env -i CLEAN_ENV=1 PATH=/usr/bin:/bin:/usr/sbin:/sbin HOME="$WORK/home" LC_ALL=C \
    MACOSX_DEPLOYMENT_TARGET=26.0 BUILDS_WORK="$WORK" ZERO_AR_DATE=1 \
    SOURCE_DATE_EPOCH="${SOURCE_DATE_EPOCH:-1767225600}" UPSTREAM_TESTS="${UPSTREAM_TESTS:-}" \
    /bin/sh "$0" "$@"
fi
mkdir -p "$WORK/stage"
JOBS=$(sysctl -n hw.ncpu)
SDK=$(xcrun --show-sdk-path)

tools() {
  mkdir -p "$WORK/tools"
  for tool in "$@"; do
    [ -x "/opt/homebrew/bin/$tool" ] || { echo "FAIL tools: /opt/homebrew/bin/$tool is missing"; exit 1; }
    ln -sf "/opt/homebrew/bin/$tool" "$WORK/tools/$tool"
  done
  case ":$PATH:" in *":$WORK/tools:"*) ;; *) PATH=$WORK/tools:$PATH ;; esac
  export PATH PKG_CONFIG_LIBDIR="${PKG_CONFIG_LIBDIR:-$DEPS/none}"
}

dep() {
  for wanted in "$@"; do /bin/sh "$ROOT/Builds/deps/$wanted/build.sh" || exit 1; done
}

dep_begin() {
  DEP=$DEPS/$1
  dep_lock=$DEPS/.lock-$1
  dep_stamp=$DEP/.built-$2
  mkdir -p "$DEPS"
  until mkdir "$dep_lock" 2>/dev/null; do sleep 2; done
  trap 'rmdir "$dep_lock"' EXIT
  if [ -f "$dep_stamp" ]; then
    echo "ok   dep $1 $2 (already built)"
    exit 0
  fi
  rm -rf "$DEP" "$WORK/src/dep-$1"
  mkdir -p "$WORK/src/dep-$1"
}

dep_done() {
  touch "$dep_stamp"
}

fetch() {
  local file got
  mkdir -p "$WORK/dl"
  file=$WORK/dl/$2
  [ -f "$file" ] || curl -fsSL --retry 3 -o "$file" "$1"
  got=$(shasum -a 256 "$file" | cut -d' ' -f1)
  [ "$got" = "$3" ] || { echo "checksum mismatch: $2"; exit 1; }
  echo "$file"
}

step() {
  local name=$1 start
  shift
  mkdir -p "$WORK/logs"
  start=$(date +%s)
  if "$@" >"$WORK/logs/$name.log" 2>&1; then
    echo "ok   $name $(($(date +%s) - start))s"
  else
    echo "FAIL $name (see $WORK/logs/$name.log)"
    tail -15 "$WORK/logs/$name.log"
    exit 1
  fi
}

suite() {
  local name=$1 summary=$2
  shift 2
  [ "${UPSTREAM_TESTS:-}" = 1 ] || return 0
  mkdir -p "$WORK/logs" "$WORK/suite-tmp"
  (export TMPDIR="$WORK/suite-tmp" && exec perl -e 'setpgrp(0, 0); exec @ARGV' "$@") \
    >"$WORK/logs/$name.log" 2>&1 || true
  rm -rf "$WORK/suite-tmp"
  [ -n "$summary" ] || return 0
  grep -E "$summary" "$WORK/logs/$name.log" && return 0
  echo "FAIL $name (see $WORK/logs/$name.log)"
  exit 1
}

programs_in() {
  find "$1" -type f \( -perm +111 -o -name '*.dylib' -o -name '*.so' -o -name '*.bundle' \) -exec sh -c 'file -b "$1" | grep -q "^Mach-O" && echo "$1"' _ {} \;
}

gate() {
  programs_in "$1" | while read -r program; do
    bad=$(otool -L "$program" | tail -n +2 | awk '{print $1}' |
      grep -v -E '^(/usr/lib/|/System/Library/|@loader_path/|@rpath/)' || true)
    [ -z "$bad" ] || { echo "FAIL gate: $program links $bad"; exit 1; }
    minos=$(vtool -show-build "$program" | awk '$1 == "minos" {print $2}')
    [ "$minos" = "$MACOSX_DEPLOYMENT_TARGET" ] || { echo "FAIL gate: $program minos $minos"; exit 1; }
  done
  echo "ok   gate"
}

sign() {
  programs_in "$1" | while read -r program; do
    codesign --force --sign - "$program" 2>/dev/null
    codesign --verify --strict "$program"
  done
  echo "ok   sign (ad hoc)"
}

# An archive we host (no PARTS) is the same bytes on every run: names in order, no owner, one
# time for every file, no time in the gzip header. One whose program the app fetches from its
# maker stands in for the maker's files and keeps their times.
pack() {
  local name=$1 version=$2 licence=$3 archive makers
  mkdir -p "$OUT"
  archive=$OUT/$name-$version-arm64.tar.gz
  python3 -I - "$WORK/stage/$name-$version" "$archive" "${PARTS:+kept}" <<'PY'
import gzip, os, sys, tarfile
folder, archive, kept = sys.argv[1:4]
def same(entry):
    entry.uid = entry.gid = 0
    entry.uname = entry.gname = ""
    entry.mtime = int(entry.mtime) if kept else int(os.environ["SOURCE_DATE_EPOCH"])
    return entry
with open(archive, "wb") as raw:
    with gzip.GzipFile(filename="", fileobj=raw, mode="wb", compresslevel=6, mtime=0) as packed:
        with tarfile.open(fileobj=packed, mode="w", format=tarfile.PAX_FORMAT) as tar:
            tar.add(folder, arcname=os.path.basename(folder), filter=same)
PY
  makers=
  [ -z "${PARTS:-}" ] || makers=",
  \"parts\": [$(printf '%s\n' "$PARTS" | paste -sd, -)]"
  [ -z "${MOVES:-}" ] || makers="$makers,
  \"moves\": {$MOVES}"
  [ -z "${LINKS:-}" ] || makers="$makers,
  \"links\": {$LINKS}"
  cat >"$OUT/$name-$version.json" <<JSON
{
  "name": "$name",
  "version": "$version",
  "build": ${BUILD:-1},
  "file": "$(basename "$archive")",
  "size": $(stat -f %z "$archive"),
  "sha256": "$(shasum -a 256 "$archive" | cut -d' ' -f1)",
  "minimumMacOS": "$MACOSX_DEPLOYMENT_TARGET",
  "architecture": "arm64",
  "licence": "$licence"$makers
}
JSON
  echo "ok   pack $archive"
}

part() {
  printf '{"url": "%s", "size": %s, "sha256": "%s"%s}\n' "$1" "$(stat -f %z "$2")" \
    "$(shasum -a 256 "$2" | cut -d' ' -f1)" "${3:+, $3}"
}
