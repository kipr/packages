#!/bin/sh
# Build the signed APT repository from packages.txt into an output directory.
#
# Usage: scripts/build.sh [OUTPUT_DIR]   (default: site)
#
# Set KEYRING to use another public keyring (CI does this to test pull requests
# with a throwaway key).
#
# Needs: curl, sha256sum, dpkg-deb, reprepro, gpg with the signing key imported, sqv.
# Every run starts from an empty reprepro database, so the result depends only on
# packages.txt and the keyring in this repository.
set -eu

ROOT=$(cd "$(dirname "$0")/.." && pwd)
OUT=$(mkdir -p "${1:-site}" && cd "${1:-site}" && pwd)
KEYRING="${KEYRING:-$ROOT/keyring/kipr-archive-keyring.pgp}"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

if [ ! -s "$KEYRING" ]; then
    echo "error: $KEYRING is missing; see README.md, 'Signing key'" >&2
    exit 1
fi
if [ -n "$(ls -A "$OUT")" ]; then
    echo "error: output directory $OUT is not empty" >&2
    exit 1
fi

mkdir -p "$WORK/debs"

# 1. Fetch every package in the manifest and check its hash.
grep -v -e '^[[:space:]]*#' -e '^[[:space:]]*$' "$ROOT/packages.txt" |
while read -r url sha; do
    [ -n "$sha" ] || { echo "error: no sha256 for $url" >&2; exit 1; }
    file="$WORK/debs/$(basename "$url")"
    echo "fetch $url"
    curl -fsSL --retry 3 -o "$file" "$url"
    echo "$sha  $file" | sha256sum -c --quiet - || { echo "error: sha256 mismatch for $url" >&2; exit 1; }
done

# 2. Build kipr-archive-keyring from the committed public key, so a key
#    rotation can reach devices as an ordinary package upgrade.
KR="$WORK/keyring-pkg"
mkdir -p "$KR/DEBIAN" "$KR/usr/share/keyrings"
install -m 0644 "$KEYRING" "$KR/usr/share/keyrings/kipr-archive-keyring.pgp"
cat > "$KR/DEBIAN/control" <<EOF
Package: kipr-archive-keyring
Version: $(cat "$ROOT/keyring/VERSION")
Architecture: all
Maintainer: KISS Institute for Practical Robotics
Section: misc
Priority: optional
Description: OpenPGP key for the KIPR APT repository
 Installs the key that signs the KIPR package repository to
 /usr/share/keyrings/kipr-archive-keyring.pgp.
EOF
dpkg-deb --root-owner-group --build "$KR" "$WORK/debs/kipr-archive-keyring.deb" >/dev/null

# 3. Assemble and sign the repository.
reprepro --confdir "$ROOT/conf" --dbdir "$WORK/db" --outdir "$OUT" \
    includedeb trixie "$WORK"/debs/*.deb

# 4. Check the signature with sqv, the verifier apt uses on Debian 13, against
#    the committed keyring. This fails if CI signed with any other key.
#    (CI also runs a real `apt update` in a trixie container; see the workflow.)
for dist in "$OUT"/dists/*/; do
    sqv --keyring "$KEYRING" "$dist/Release.gpg" "$dist/Release" >/dev/null
done
echo "signature verified with sqv"

# 5. Things devices need to bootstrap.
install -m 0644 "$KEYRING" "$OUT/kipr-archive-keyring.pgp"
install -m 0644 "$ROOT/client/kipr.sources" "$OUT/kipr.sources"
rm -rf "$OUT/db" "$OUT/conf"

reprepro --confdir "$ROOT/conf" --dbdir "$WORK/db" --outdir "$OUT" list trixie
