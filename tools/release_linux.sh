#!/bin/sh
# Builds the Linux release and packs it: release/estrato-<version>-linux-x86_64.tar.gz
# and its .sha256. Run it on Linux, from the root of the project:
#
#   sh tools/release_linux.sh 1.1.0
#
# Needs lazbuild, the LCL and the Qt6 binding (Debian: fpc, lazarus,
# libqt6pas-dev). The application uses Qt6: the GTK2 edit control has no undo.
set -eu

VERSION="${1:?usage: sh tools/release_linux.sh <version>}"
cd "$(dirname "$0")/.."
LICENSES="${LAZARUS_LICENSES:-/usr/share/doc/lcl-units-4.0}"

lazbuild --build-mode="Release Linux" --ws=qt6 src/estrato.lpi
lazbuild --build-mode="Release Linux" --ws=nogui src/cli/estrato_cli.lpi

NAME="estrato-$VERSION-linux-x86_64"
STAGE="$(mktemp -d)"
trap 'rm -rf "${STAGE:?}"' EXIT
OUT="$STAGE/$NAME"
mkdir -p "$OUT/languages" "$OUT/docs" "$OUT/licenses"
cp release/linux/estrato release/linux/estrato-cli "$OUT/"
cp src/languages/*.po "$OUT/languages/"
for FILE in README.md LICENSE; do
  if [ -f "$FILE" ]; then cp "$FILE" "$OUT/"; fi
done
for FILE in MANUAL.md MANUAL.pt-BR.md FORMAT.md; do
  if [ -f "docs/$FILE" ]; then cp "docs/$FILE" "$OUT/docs/"; fi
done
for LIB in HashLib4Pascal SimpleBaseLib4Pascal CryptoLib4Pascal; do
  cp "libs/$LIB/LICENSE" "$OUT/licenses/$LIB.txt"
done
if [ -f "$LICENSES/copyright" ]; then
  cp "$LICENSES/copyright" "$OUT/licenses/Lazarus.txt"
fi
if [ -f /usr/share/common-licenses/LGPL-2 ]; then
  cp /usr/share/common-licenses/LGPL-2 "$OUT/licenses/LGPL-2.txt"
fi
cat > "$OUT/THIRD-PARTY.txt" <<'EOT'
Estrato is released under the MIT license (see LICENSE). The programs also contain the work of
other projects:

- HashLib4Pascal, SimpleBaseLib4Pascal and CryptoLib4Pascal, MIT licenses (licenses/)
  https://github.com/Xor-el
- Lazarus Component Library and Free Pascal runtime library, LGPL with a linking exception
  (licenses/Lazarus.txt and licenses/LGPL-2.txt)
  https://www.lazarus-ide.org and https://www.freepascal.org
  languages/lclstrconsts.pt_BR.po is the translation that comes with Lazarus.

They use these libraries, which are not included: SQLite 3, and Qt 6 with the libQt6Pas binding.
EOT
chmod 755 "$OUT/estrato" "$OUT/estrato-cli"

tar --owner=0 --group=0 --numeric-owner -C "$STAGE" -czf "release/$NAME.tar.gz" "$NAME"
(cd release && sha256sum "$NAME.tar.gz" > "$NAME.tar.gz.sha256")
echo "Created release/$NAME.tar.gz"
