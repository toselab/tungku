#!/bin/sh
VERSION=2.11.4
URL=https://getcomposer.org/download/$VERSION/composer.phar
SHA256=564e8ef1c09f08d3e3244b652e61379ee5153a8ea014debce0490ac9f81ec8de

. "$(dirname "$0")/../common.sh"

php=$(ls -d "$WORK"/stage/php-*/bin/php 2>/dev/null | sort -V | tail -1)
[ -x "$php" ] || { echo "FAIL composer needs a built PHP: run Builds/php/build.sh first"; exit 1; }
release=$(fetch "$URL" "composer-$VERSION.phar" "$SHA256")
stage=$WORK/stage/composer-$VERSION
rm -rf "$stage"
mkdir -p "$stage/LICENSES"
cp "$release" "$stage/composer.phar"
"$php" -n -r 'echo file_get_contents("phar://" . $argv[1] . "/LICENSE");' "$stage/composer.phar" \
  >"$stage/LICENSES/composer"
grep -q "Permission is hereby granted" "$stage/LICENSES/composer" || { echo "FAIL no licence in the archive"; exit 1; }
cat >"$stage/BUILD-INFO.json" <<JSON
{"name": "composer", "version": "$VERSION", "source": "$URL", "sourceSha256": "$SHA256", "built": "by its maker"}
JSON
PARTS=$(
  part "$URL" "$release" '"name": "composer.phar"'
  printf '{"text": %s, "into": "LICENSES", "name": "composer"}\n' \
    "$(python3 -I -c 'import json, sys; print(json.dumps(open(sys.argv[1]).read()))' "$stage/LICENSES/composer")"
)
pack composer "$VERSION" MIT

run="$WORK/test run composer"
rm -rf "$run"
mkdir -p "$run/home"
tar -xf "$OUT/composer-$VERSION-arm64.tar.gz" -C "$run"
said=$(COMPOSER_HOME="$run/home" "$php" -n "$run/composer-$VERSION/composer.phar" --version --no-ansi 2>&1)
rm -rf "$run"
case $said in
"Composer version $VERSION "*) echo "ok   test (our PHP runs it from a path with a space: $said)" ;;
*) echo "FAIL test: $said"; exit 1 ;;
esac
cat "$OUT/composer-$VERSION.json"
