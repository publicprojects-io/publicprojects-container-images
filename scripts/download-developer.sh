#!/bin/sh
# Download the developer tools that come from neither the distribution nor npm, check
# them against the checksums in the Containerfile, and lay them out under /out.
# usage: download-developer.sh ARCH
set -eu

case $1 in
    amd64) node_arch=x64 vix_arch=x86_64 node_sum=$NODE_SHA256_AMD64 vix_sum=$VIX_SHA256_AMD64 ;;
    arm64) node_arch=arm64 vix_arch=aarch64 node_sum=$NODE_SHA256_ARM64 vix_sum=$VIX_SHA256_ARM64 ;;
    *) echo "unsupported architecture" >&2; exit 1 ;;
esac

# fetch URL SHA256 DIRECTORY
fetch() {
    curl -fsSL --proto '=https' --retry 5 -o /tmp/archive "$1"
    echo "$2  /tmp/archive" | sha256sum -c -
    mkdir -p "$3"
    tar -xJf /tmp/archive -C "$3" --strip-components=1 --no-same-owner
    rm /tmp/archive
}

fetch "https://nodejs.org/dist/v$NODE_VERSION/node-v$NODE_VERSION-linux-$node_arch.tar.xz" \
    "$node_sum" /out/opt/node
fetch "https://github.com/vixide/vix/releases/download/$VIX_VERSION/vix-tui-$vix_arch-unknown-linux-gnu.tar.xz" \
    "$vix_sum" /vix
install -D -m 0755 /vix/vix /out/usr/local/bin/vix
install -D -m 0644 /vix/LICENSE /out/usr/local/share/doc/vix/LICENSE
