#!/bin/sh
VERSION=2.4.72
URL=https://archive.apache.org/dist/httpd/httpd-$VERSION.tar.bz2
SHA256=da1f6afbe82a8f4425a0b1990c7faf1f8dc0432e12ed540680c6d9054ec37051
BUILD=2
TEST_PORT=16430
TEST_TLS_PORT=16431

. "$(dirname "$0")/../common.sh"

dep openssl pcre2 apr-util nghttp2
built() { ls -A "$DEPS/$1" | sed -n 's/^\.built-//p'; }
PKG_CONFIG_LIBDIR=$DEPS/nghttp2/lib/pkgconfig:$DEPS/openssl/lib/pkgconfig
tools pkg-config
source_archive=$(fetch "$URL" "httpd-$VERSION.tar.bz2" "$SHA256")
src=$WORK/src/httpd
prefix=$WORK/prefix/httpd
stage=$WORK/stage/httpd-$VERSION
rm -rf "$src" "$stage" "$prefix" "$prefix.moved"
mkdir -p "$src" "$stage/bin" "$stage/modules" "$stage/conf" "$stage/LICENSES"
tar -xf "$source_archive" -C "$src" --strip-components=1
cd "$src"
step httpd-configure ./configure --prefix="$prefix" \
  --with-apr="$DEPS/apr" --with-apr-util="$DEPS/apr-util" \
  --with-pcre="$DEPS/pcre2/bin/pcre2-config" \
  --with-ssl="$DEPS/openssl" --with-nghttp2="$DEPS/nghttp2" --with-z="$SDK/usr" \
  --enable-mpms-shared=all --enable-mods-shared=most \
  --enable-ssl --enable-http2 --enable-rewrite \
  --enable-proxy --enable-proxy-fcgi --enable-proxy-http --enable-proxy-wstunnel \
  --enable-headers --enable-deflate --enable-expires --enable-remoteip \
  --enable-authz-host --enable-dir --enable-mime --enable-log-config --enable-unixd
step httpd-make make -j"$JOBS"
step httpd-install make install
programs_in "$prefix/bin" | while read -r program; do cp "$program" "$stage/bin/"; done
cp "$prefix"/modules/*.so "$stage/modules/"
cp "$prefix/conf/mime.types" "$prefix/conf/magic" "$stage/conf/"
cp -R "$prefix/error" "$prefix/icons" "$stage/"
cat LICENSE NOTICE >"$stage/LICENSES/httpd"
for library in openssl pcre2 apr apr-util nghttp2; do
  cp "$DEPS/$library/LICENSES/$library" "$stage/LICENSES/"
done
cat >"$stage/BUILD-INFO.json" <<JSON
{"name": "httpd", "version": "$VERSION", "source": "$URL", "sourceSha256": "$SHA256", "libraries": {"openssl": "$(built openssl)", "pcre2": "$(built pcre2)", "apr": "$(built apr)", "apr-util": "$(built apr-util)", "nghttp2": "$(built nghttp2)"}, "deploymentTarget": "$MACOSX_DEPLOYMENT_TARGET", "sdk": "$(xcrun --show-sdk-version)"}
JSON
if grep -rIl "$WORK" "$stage"; then
  echo "FAIL stage: the files above carry the build prefix"
  exit 1
fi
gate "$stage"
sign "$stage"
pack httpd "$VERSION" Apache-2.0

fail() {
  echo "FAIL test: $1"
  exit 1
}
run="$WORK/test run httpd"
program="$run/httpd-$VERSION"
rm -rf "$run"
mkdir -p "$run/logs" "$run/run" "$run/tls" "$run/htdocs"
tar -xf "$OUT/httpd-$VERSION-arm64.tar.gz" -C "$run"
mv "$prefix" "$prefix.moved"
for port in $TEST_PORT $TEST_TLS_PORT; do
  if lsof -nP -iTCP:$port -sTCP:LISTEN >/dev/null; then fail "port $port is in use"; fi
done
cp "$ROOT/Builds/httpd/test/httpd.conf" "$run/httpd.conf"
cp "$ROOT/Builds/httpd/test/htaccess" "$run/htdocs/.htaccess"
echo "hello from httpd" >"$run/htdocs/index.html"
echo "rewritten by .htaccess" >"$run/htdocs/rewritten.txt"
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj /CN=localhost \
  -addext subjectAltName=IP:127.0.0.1 -keyout "$run/tls/key.pem" -out "$run/tls/cert.pem" \
  2>/dev/null
set -- -d "$program" -f "$run/httpd.conf" -C "Define RUN \"$run\"" \
  -C "Define PORT $TEST_PORT" -C "Define TLS_PORT $TEST_TLS_PORT"
"$program/bin/httpd" "$@" -t 2>&1 | grep -q '^Syntax OK$' || fail "httpd -t"
modules=$("$program/bin/httpd" "$@" -M 2>&1)
for module in ssl http2 rewrite proxy_fcgi headers deflate expires remoteip; do
  echo "$modules" | grep -q " ${module}_module " || fail "module $module is not loaded"
done
"$program/bin/httpd" "$@" -DFOREGROUND >"$WORK/logs/httpd-test.log" 2>&1 &
pid=$!
trap 'kill $pid 2>/dev/null' EXIT
http=http://127.0.0.1:$TEST_PORT
tries=0
until [ "$(curl -s -o /dev/null -w '%{http_code}' "$http/")" = 200 ]; do
  tries=$((tries + 1))
  [ $tries -lt 50 ] || fail "no HTTP 200"
  sleep 0.1
done
answer=$(curl -s -o /dev/null -D - --cacert "$run/tls/cert.pem" "https://127.0.0.1:$TEST_TLS_PORT/")
echo "$answer" | grep -q '^HTTP/2 200' || fail "no HTTP/2 200 over TLS"
echo "$answer" | grep -qi '^x-smoke-test: mod_headers' || fail "no header from mod_headers"
[ "$(curl -s "$http/pretty/42")" = "rewritten by .htaccess" ] || fail "rewrite from .htaccess"
kill $pid
wait $pid 2>/dev/null || true
trap - EXIT
rm -rf "$run" "$prefix.moved"
echo "ok   test (Syntax OK, 8 modules in -M, HTTP 200, HTTP/2 200 over TLS with a mod_headers header, .htaccess rewrite; path with a space, build prefix moved away)"
cat "$OUT/httpd-$VERSION.json"
