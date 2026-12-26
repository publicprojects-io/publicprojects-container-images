#!/bin/sh
# Build the runtime root filesystem from verified packages. Maintainer scripts
# never run; the few effects we need from them are reproduced below.
# usage: assemble.sh VARIANT ARCH VERSION
set -eu
variant=$1
arch=$2
version=$3
root=/rootfs

fail() { echo "assemble: $*" >&2; exit 1; }

# 1. The packages must be exactly the ones reviewed in version control.
diff -u "/locks/$variant.$arch.txt" /lock.txt \
    || fail "packages differ from the reviewed locks/$variant.$arch.txt; run bin/update"
(cd /debs && sha256sum --quiet -c /lock.txt)

# 2. Unpack. Record each package's metadata where scanners look for it.
mkdir -p "$root/usr/lib" "$root/usr/lib64" "$root/usr/bin" "$root/usr/sbin"
for d in bin lib lib64 sbin; do ln -s "usr/$d" "$root/$d"; done
mkdir -p "$root/var/lib/dpkg/status.d"
for deb in /debs/*.deb; do
    name=$(dpkg-deb -f "$deb" Package)
    dpkg-deb --fsys-tarfile "$deb" | tar -x --keep-directory-symlink -C "$root"
    dpkg-deb -f "$deb" >"$root/var/lib/dpkg/status.d/$name"
done

# The image's name includes the version, so it must be true. Debian's point release
# has its own field; Ubuntu's VERSION_ID is already complete.
# shellcheck source=/dev/null
found=$(. "$root/usr/lib/os-release" && echo "${DEBIAN_VERSION_FULL:-$VERSION_ID}")
[ "$found" = "$version" ] || fail "this is version $found, not $version; run bin/update"

# 3. CA bundle, as update-ca-certificates would write it.
mkdir -p "$root/etc/ssl/certs"
find "$root/usr/share/ca-certificates" -name '*.crt' | LC_ALL=C sort \
    | while read -r crt; do cat "$crt"; echo; done | grep . \
    >"$root/etc/ssl/certs/ca-certificates.crt"
rm -rf "$root/usr/share/ca-certificates"

# 4. Remove every program and script, then data a service does not need.
#    gconv modules load by name from input-controlled charsets (CVE-2024-2961).
(
    cd "$root"
    rm -rf usr/bin/* usr/sbin/* usr/lib/*/gconv usr/lib/*/audit \
        usr/lib/systemd usr/lib/tmpfiles.d usr/share/base-files usr/share/bug \
        usr/share/info usr/share/lintian usr/share/locale usr/share/man \
        etc/profile.d etc/update-motd.d etc/skel root/.[!.]*
)
# Keep the copyright files: the licenses require them.
find "$root/usr/share/doc" \( -type f -o -type l \) ! -name copyright -delete
find "$root/usr/share/doc" -type d -empty -delete

# 5. Accounts. The UID is above 10000 so it cannot match a real host user, and
#    well below 65536 so --userns=auto reserves about 10000 IDs, not 65536.
cat >"$root/etc/passwd" <<EOF
root:x:0:0:root:/nonexistent:/usr/sbin/nologin
app:x:10001:10001:app:/app:/usr/sbin/nologin
nobody:x:65534:65534:nobody:/nonexistent:/usr/sbin/nologin
EOF
cat >"$root/etc/group" <<EOF
root:x:0:
app:x:10001:
nogroup:x:65534:
EOF
echo 'hosts: files dns' >"$root/etc/nsswitch.conf"
ln -sf /usr/share/zoneinfo/Etc/UTC "$root/etc/localtime"

# 6. Permissions: root owns everything, and only /tmp is writable by others.
mkdir -p "$root/app" "$root/tmp"
chown -hR 0:0 "$root"
find "$root" -type f -exec chmod u-s,g-s,go-w {} +
find "$root" -type d -exec chmod 0755 {} +
chmod 1777 "$root/tmp"

# 7. Every library that something needs must be present.
find "$root" -type f | while read -r f; do
    readelf -d "$f" 2>/dev/null | sed -n 's/.*(NEEDED).*\[\(.*\)\]/\1/p'
done | sort -u | while read -r lib; do
    [ -n "$(find "$root/usr/lib" "$root/usr/lib64" -name "$lib")" ] || echo "$lib"
done >/missing
[ ! -s /missing ] || fail "missing libraries: $(tr '\n' ' ' </missing)"
