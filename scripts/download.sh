#!/bin/sh
# Download the listed packages, exactly and without dependency resolution, and
# record their checksums. apt verifies each one against the distribution's signatures.
# assemble.sh later proves that no shared library is missing.
# usage: download.sh VARIANT ARCH
set -eu
variant=$1
arch=$2

lists=/packages/base.list
[ "$variant" = base ] || lists="$lists /packages/$variant.list"
# shellcheck disable=SC2086 # word splitting is intended
packages=$(sed 's/#.*//' $lists | tr -s ' \t' '\n' | grep . | sort -u)

apt_get() { apt-get -o "APT::Architecture=$arch" -o "APT::Architectures=$arch" "$@"; }

mkdir -p /debs
cd /debs
apt_get update
# shellcheck disable=SC2086
apt_get -o APT::Sandbox::User=root download $packages
sha256sum -- *.deb >/lock.txt
cat /lock.txt
