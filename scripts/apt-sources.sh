#!/bin/sh
# Point apt at one dated archive, including security updates.
# usage: apt-sources.sh SUITE ARCHIVE SECURITY_ARCHIVE KEYRING
set -eu
suite=$1
archive=$2
security=$3
keyring=$4

rm -rf /etc/apt/sources.list /etc/apt/sources.list.d/*
cat >/etc/apt/sources.list.d/snapshot.sources <<EOF
# Release files in an old snapshot are past their Valid-Until date by design, so
# that check is off. Signatures are still verified. bin/update keeps this fresh.
Types: deb
URIs: $archive
Suites: $suite $suite-updates
Components: main
Signed-By: $keyring
Check-Valid-Until: no

Types: deb
URIs: $security
Suites: $suite-security
Components: main
Signed-By: $keyring
Check-Valid-Until: no
EOF
cat >/etc/apt/apt.conf.d/90snapshot <<EOF
Acquire::Retries "5";
APT::Install-Recommends "false";
EOF
