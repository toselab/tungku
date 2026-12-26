#!/bin/sh
VERSION=0.2.7
URL=https://github.com/yaml/libyaml/releases/download/$VERSION/yaml-$VERSION.tar.gz
SHA256=0c39256b8be0fc689f5c7bfdea1bc9f3fb1fd648468fd3cc6fd375e09ffb6f13

. "$(dirname "$0")/../../common.sh"

dep_begin libyaml "$VERSION"
archive=$(fetch "$URL" "yaml-$VERSION.tar.gz" "$SHA256")
tar -xf "$archive" -C "$WORK/src/dep-libyaml" --strip-components=1
cd "$WORK/src/dep-libyaml"
step libyaml-configure ./configure --prefix="$DEP" --disable-shared --enable-static --with-pic
step libyaml-make make -j"$JOBS"
step libyaml-install make install
mkdir -p "$DEP/LICENSES"
cp License "$DEP/LICENSES/libyaml"
dep_done
echo "ok   dep libyaml $VERSION: static in $DEP"
