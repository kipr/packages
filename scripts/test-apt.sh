#!/bin/sh
# Point apt at a built repository and fail on any warning or error.
# Run as root on Debian trixie (CI runs it in the debian:trixie container).
#
# Usage: scripts/test-apt.sh SITE_DIR
set -eu

SITE=$(cd "$1" && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

dpkg --add-architecture arm64
mkdir -p "$TMP/sources.list.d"
sed "s#^URIs: .*#URIs: file:$SITE#; s#^Signed-By: .*#Signed-By: $SITE/kipr-archive-keyring.pgp#" \
    "$SITE/kipr.sources" > "$TMP/sources.list.d/kipr.sources"

# Only our source, so a Debian mirror hiccup can't fail the check.
cat > "$TMP/apt.conf" <<CONF
Dir::Etc::SourceList "/dev/null";
Dir::Etc::SourceParts "$TMP/sources.list.d";
CONF
export APT_CONFIG="$TMP/apt.conf"
apt-get update 2>&1 | tee "$TMP/log"
if grep -E '^(W|E|Err):' "$TMP/log"; then
    echo "error: apt reported problems with the repository" >&2
    exit 1
fi

# Every package in the index must be visible to apt.
for pkg in $(sed -n 's/^Package: //p' "$SITE"/dists/trixie/main/binary-arm64/Packages); do
    apt-cache show "$pkg" >/dev/null
    echo "ok $pkg"
done
