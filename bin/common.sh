# Shared settings. Source this file; do not run it.
# shellcheck shell=sh disable=SC2034
set -eu
cd "$(dirname "$0")/.."

# The directory of the distribution to work on: debian-13 or ubuntu-26.10.
DISTRO=${DISTRO:-debian-13}
[ -f "$DISTRO/settings" ] || { echo "error: no $DISTRO/settings" >&2; exit 1; }

VARIANTS=${VARIANTS-base openssl libpq}
case "$(uname -m)" in
    arm64 | aarch64) HOST_ARCH=arm64 ;;
    *) HOST_ARCH=amd64 ;;
esac
# For example: ARCHES="arm64 amd64" bin/build
ARCHES=${ARCHES:-$HOST_ARCH}

setting() { sed -n "s/^$1=//p" "$DISTRO/settings"; }

ID=${DISTRO%%-*}-$(setting VERSION) # such as debian-13.8
NAME=high-security-$ID
RUNTIME=localhost/$NAME-runtime
BUILDER=localhost/$NAME-builder
DEVELOPER=localhost/developer-$ID

# 20261225T000000Z -> seconds since 1970, with BSD or GNU date.
epoch() {
    date -u -j -f %Y%m%dT%H%M%SZ "$1" +%s 2>/dev/null \
        || date -u -d "$(echo "$1" | sed 's/T.*//')" +%s
}

build() {
    podman build --build-arg-file "$DISTRO/settings" --build-arg "DISTRO=$DISTRO" \
        --build-arg "NAME=$NAME" --timestamp "$(epoch "$(setting SNAPSHOT)")" "$@" .
}

die() { echo "error: $*" >&2; exit 1; }
