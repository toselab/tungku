#!/bin/sh
VERSION=1.30.9
URL=https://nginx.org/download/nginx-$VERSION.tar.gz
SHA256=ac9d2bdee6da1f98e12eedf25775048dab2ca2253a4979f54f0402eaaf414039
BUILD=2
TEST_PORT=16420
TEST_TLS_PORT=16421

. "$(dirname "$0")/../common.sh"

dep openssl pcre2
built() { ls -A "$DEPS/$1" | sed -n 's/^\.built-//p'; }
source_archive=$(fetch "$URL" "nginx-$VERSION.tar.gz" "$SHA256")
src=$WORK/src/nginx
prefix=$WORK/prefix/nginx
stage=$WORK/stage/nginx-$VERSION
rm -rf "$src" "$stage" "$prefix" "$prefix.moved"
mkdir -p "$src" "$stage/sbin" "$stage/conf" "$stage/LICENSES"
tar -xf "$source_archive" -C "$src" --strip-components=1
cd "$src"
step nginx-configure ./configure --prefix="$prefix" \
  --with-http_ssl_module --with-http_v2_module --with-http_realip_module \
  --with-cc-opt="-I$DEPS/openssl/include -I$DEPS/pcre2/include" \
  --with-ld-opt="-L$DEPS/openssl/lib -L$DEPS/pcre2/lib"
step nginx-make make -j"$JOBS"
step nginx-install make install
cp "$prefix/sbin/nginx" "$stage/sbin/"
for file in mime.types fastcgi.conf fastcgi_params scgi_params uwsgi_params; do
  cp "$prefix/conf/$file" "$stage/conf/"
done
cp LICENSE "$stage/LICENSES/nginx"
cp "$DEPS/openssl/LICENSES/openssl" "$DEPS/pcre2/LICENSES/pcre2" "$stage/LICENSES/"
cat >"$stage/BUILD-INFO.json" <<JSON
{"name": "nginx", "version": "$VERSION", "source": "$URL", "sourceSha256": "$SHA256", "libraries": {"openssl": "$(built openssl)", "pcre2": "$(built pcre2)"}, "deploymentTarget": "$MACOSX_DEPLOYMENT_TARGET", "sdk": "$(xcrun --show-sdk-version)"}
JSON
if grep -rIl "$WORK" "$stage"; then
  echo "FAIL stage: the files above carry the build prefix"
  exit 1
fi
gate "$stage"
sign "$stage"
pack nginx "$VERSION" BSD-2-Clause

fail() {
  echo "FAIL test: $1"
  exit 1
}
run="$WORK/test run nginx"
program="$run/nginx-$VERSION"
rm -rf "$run"
mkdir -p "$run/logs" "$run/tls" "$run/htdocs"
tar -xf "$OUT/nginx-$VERSION-arm64.tar.gz" -C "$run"
mv "$prefix" "$prefix.moved"
for port in $TEST_PORT $TEST_TLS_PORT; do
  if lsof -nP -iTCP:$port -sTCP:LISTEN >/dev/null; then fail "port $port is in use"; fi
done
sed -e "s|@NGINX@|$program|" -e "s|@PORT@|$TEST_PORT|" -e "s|@TLS_PORT@|$TEST_TLS_PORT|" \
  "$ROOT/Builds/nginx/test/nginx.conf" >"$run/nginx.conf"
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj /CN=localhost \
  -addext subjectAltName=IP:127.0.0.1 -keyout "$run/tls/key.pem" -out "$run/tls/cert.pem" \
  2>/dev/null
yes "hello from nginx" | head -100 >"$run/htdocs/index.html"
set -- -p "$run/" -c "$run/nginx.conf" -e "$run/logs/error.log"
"$program/sbin/nginx" "$@" -t >"$WORK/logs/nginx-test.log" 2>&1 || fail "nginx -t"
"$program/sbin/nginx" "$@" >>"$WORK/logs/nginx-test.log" 2>&1 &
pid=$!
trap 'kill $pid 2>/dev/null' EXIT
http=http://127.0.0.1:$TEST_PORT
tries=0
until [ "$(curl -s -o /dev/null -w '%{http_code}' -H 'X-Forwarded-For: 203.0.113.9' "$http/")" = 200 ]; do
  tries=$((tries + 1))
  [ $tries -lt 50 ] || fail "no HTTP 200"
  sleep 0.1
done
curl -s -o /dev/null -D - --cacert "$run/tls/cert.pem" "https://127.0.0.1:$TEST_TLS_PORT/" |
  grep -q '^HTTP/2 200' || fail "no HTTP/2 200 over TLS"
curl -s -o /dev/null -D - -H 'Accept-Encoding: gzip' "$http/" |
  grep -qi '^content-encoding: gzip' || fail "no gzip answer"
curl -s --compressed "$http/" | cmp -s - "$run/htdocs/index.html" || fail "gzip body differs"
[ "$(curl -s "$http/re/42")" = "pcre 42" ] || fail "regex location"
grep -q '^203\.0\.113\.9 ' "$run/logs/access.log" || fail "realip not in the access log"
kill $pid
wait $pid 2>/dev/null || true
trap - EXIT
rm -rf "$run" "$prefix.moved"
echo "ok   test (-t, HTTP 200, HTTP/2 200 over TLS, gzip, regex location, realip; path with a space, build prefix moved away)"
cat "$OUT/nginx-$VERSION.json"
