# High-security images: small runtimes, and matching builders. Debian and Ubuntu share
# this file; DISTRO names the directory with each one's settings, packages, and locks.
# Build with bin/build, which passes the settings.
#
# Targets:
#   runtime       No shell, no package manager, non-root. Ship this.
#   builder       The distribution with a C toolchain. Compile in this; never ship it.
#   builder-rust  builder plus a pinned Rust toolchain.
#   developer     builder-rust plus editors, LLVM, and Node, for work at a keyboard.
#   download      Holds /lock.txt, the package checksums. Used by bin/update.
#
# Nothing here comes from Docker or Google. Trust starts at two places:
#   1. A Fedora image, pinned by digest, which supplies apt, debootstrap, and
#      the archive keys of Debian and Ubuntu. No Fedora file reaches an output image.
#   2. Packages from the distribution's own dated archive, verified against its
#      signatures. Runtime packages are checked again against locks/.

ARG FEDORA

# ---- tools: runs on the build machine's own architecture, never emulated -----
FROM --platform=${BUILDPLATFORM} ${FEDORA} AS tools
RUN dnf -y --setopt=install_weak_deps=False install \
        apt binutils debian-keyring debootstrap diffutils dpkg findutils \
        perl-interpreter tar ubu-keyring xz zstd \
    && dnf clean all
ARG SUITE
ARG MIRROR
ARG SECURITY_MIRROR
ARG KEYRING
ARG SNAPSHOT
COPY scripts/apt-sources.sh /scripts/
RUN sh /scripts/apt-sources.sh "${SUITE}" "${MIRROR}/${SNAPSHOT}" \
        "${SECURITY_MIRROR}/${SNAPSHOT}" "${KEYRING}"

# ---- bootstrap: unpack a minimal system for the builder images --------------
FROM tools AS bootstrap
ARG SUITE
ARG DEBOOTSTRAP_SCRIPT
ARG SHA_SIZE
ARG MIRROR
ARG KEYRING
ARG SNAPSHOT
ARG TARGETARCH
# Ubuntu publishes only SHA-512 checksums. debootstrap supports them through SHA_SIZE,
# but it drops them from the package index, so let them through. It compares strictly:
# a package without a matching checksum is never accepted.
RUN sed -i 's/|^SHA256:|/|^SHA256:|^SHA512:|/' /usr/share/debootstrap/functions \
    && grep -q '|^SHA512:|' /usr/share/debootstrap/functions
# This value of "container" is debootstrap's switch for running in an unprivileged
# user namespace, where mknod is not permitted.
RUN container=mmdebstrap-unshare SHA_SIZE="${SHA_SIZE}" debootstrap --foreign --variant=minbase \
        --arch="${TARGETARCH}" --include=ca-certificates \
        --keyring="${KEYRING}" "${SUITE}" /rootfs "${MIRROR}/${SNAPSHOT}" \
        "/usr/share/debootstrap/scripts/${DEBOOTSTRAP_SCRIPT}"

# ---- system: finish the install, then apply security updates ----------------
FROM scratch AS system
ARG SUITE
ARG MIRROR
ARG SECURITY_MIRROR
ARG KEYRING
ARG SNAPSHOT
ENV DEBIAN_FRONTEND=noninteractive LANG=C.UTF-8 \
    PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin
COPY --from=bootstrap /rootfs/ /
RUN container=mmdebstrap-unshare /debootstrap/debootstrap --second-stage
COPY scripts/apt-sources.sh /usr/local/sbin/apt-sources
RUN sh /usr/local/sbin/apt-sources "${SUITE}" "${MIRROR}/${SNAPSHOT}" \
        "${SECURITY_MIRROR}/${SNAPSHOT}" "${KEYRING}" \
    && rm /usr/local/sbin/apt-sources \
    && apt-get update \
    && apt-get -y full-upgrade \
    && apt-get clean \
    && rm -rf /var/lib/apt/lists/* /var/log/* /var/cache/ldconfig/aux-cache

# ---- builder: C toolchain, plus the headers our projects link against -------
FROM system AS builder
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        binutils curl gcc g++ git libc6-dev libpq-dev libssl-dev make perl pkg-config \
    && apt-get clean \
    && rm -rf /var/lib/apt/lists/* /var/log/* /var/cache/ldconfig/aux-cache

# ---- builder-rust: same paths as the official rust image --------------------
FROM builder AS builder-rust
ARG RUST_VERSION=1.101.0
ARG RUSTUP_VERSION=1.29.4
ARG RUSTUP_SHA256_AMD64=dd881cd289f588cae10e098b675fe77e2dc66cba7246a2ef2381f33a0f363c13
ARG RUSTUP_SHA256_ARM64=62688ed6e38d7331725d3d7d6029811188350be85d74f07f6edf22929a8a9125
ENV RUSTUP_HOME=/usr/local/rustup CARGO_HOME=/usr/local/cargo \
    PATH=/usr/local/cargo/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin
RUN set -eu; \
    case "$(dpkg --print-architecture)" in \
        amd64) triple=x86_64-unknown-linux-gnu; sum="${RUSTUP_SHA256_AMD64}" ;; \
        arm64) triple=aarch64-unknown-linux-gnu; sum="${RUSTUP_SHA256_ARM64}" ;; \
        *) echo "unsupported architecture" >&2; exit 1 ;; \
    esac; \
    curl -fsSL --proto '=https' -o /tmp/rustup-init \
        "https://static.rust-lang.org/rustup/archive/${RUSTUP_VERSION}/${triple}/rustup-init"; \
    echo "${sum}  /tmp/rustup-init" | sha256sum -c -; \
    chmod +x /tmp/rustup-init; \
    /tmp/rustup-init -y --no-modify-path --profile minimal \
        --component clippy,rustfmt --default-toolchain "${RUST_VERSION}"; \
    rm /tmp/rustup-init; \
    rustc --version

# ---- developer-downloads: tools from neither the distribution nor npm -------
FROM tools AS developer-downloads
ARG TARGETARCH
ARG NODE_VERSION=26.15.1
ARG NODE_SHA256_AMD64=382e7f8a496c242fcfa2063d23d7904cb5b0629a6cb059e26548f047511e41ae
ARG NODE_SHA256_ARM64=47740c479c839dec174bfffccda8207540211c4d33031759fa168472f2fa6420
ARG VIX_VERSION=3.5.1
ARG VIX_SHA256_AMD64=46fb0d99e2eca21f144c4d3772635e51eaea066840c2260c36afdde649b6c0ce
ARG VIX_SHA256_ARM64=91f36ced7656e96962990fa89c6c3cce23d75e86bf03532893f869b94bb4ad91
COPY scripts/download-developer.sh /scripts/
RUN sh /scripts/download-developer.sh "${TARGETARCH}"

# ---- developer: a workstation, not a high-security image --------------------
FROM builder-rust AS developer
ARG DEVELOPER_COMPONENTS
RUN sed -i "s/^Components:.*/Components: ${DEVELOPER_COMPONENTS}/" \
        /etc/apt/sources.list.d/snapshot.sources \
    && apt-get update \
    && apt-get install -y --no-install-recommends \
        clang clang-format clang-tidy clangd cmake lld lldb llvm ninja-build \
        emacs-nox vim \
        bash-completion fd-find gdb jq less openssh-client procps ripgrep unzip xz-utils \
    && apt-get clean \
    && rm -rf /var/lib/apt/lists/* /var/log/* /var/cache/ldconfig/aux-cache
RUN rustup component add llvm-tools rust-analyzer rust-src
COPY --from=developer-downloads /out/ /
COPY developer/ /opt/developer/
RUN PATH="/opt/node/bin:${PATH}" npm ci --prefix /opt/developer --no-audit --no-fund --cache /tmp/npm \
    && rm -rf /tmp/npm /root/.npm
# Podman's system call filter stops lldb from turning off address randomization.
RUN echo 'settings set target.disable-aslr false' >/etc/skel/.lldbinit \
    && useradd --create-home --uid 1000 --user-group --shell /bin/bash developer \
    && chown developer: /usr/local/rustup /usr/local/rustup/* /usr/local/rustup/settings.toml \
    && mkdir /work && chown developer: /work
ENV CARGO_HOME=/home/developer/.cargo PNPM_HOME=/home/developer/.pnpm EDITOR=vim \
    PATH=/home/developer/.cargo/bin:/home/developer/.pnpm:/opt/developer/node_modules/.bin:/opt/node/bin:/usr/local/cargo/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin
USER 1000:1000
WORKDIR /work
CMD ["bash"]

# ---- download: fetch the runtime packages for the target architecture -------
FROM tools AS download
ARG TARGETARCH
ARG VARIANT=base
ARG DISTRO
COPY ${DISTRO}/packages/ /packages/
COPY scripts/download.sh /scripts/
RUN sh /scripts/download.sh "${VARIANT}" "${TARGETARCH}"

# ---- assemble: check the lock, unpack, strip, and check the result ----------
FROM download AS assemble
ARG TARGETARCH
ARG VARIANT=base
ARG DISTRO
ARG VERSION
COPY ${DISTRO}/locks/ /locks/
COPY scripts/assemble.sh /scripts/
RUN --network=none sh /scripts/assemble.sh "${VARIANT}" "${TARGETARCH}" "${VERSION}"

# ---- runtime: the image to ship ---------------------------------------------
FROM scratch AS runtime
ARG NAME
ARG VERSION
ARG SNAPSHOT
ARG VARIANT=base
LABEL org.opencontainers.image.title="${NAME}-runtime" \
      org.opencontainers.image.source="https://github.com/publicprojects-io/publicprojects-container-images" \
      org.opencontainers.image.description="High-security runtime (${VARIANT}): no shell, no package manager, non-root" \
      org.opencontainers.image.version="${VERSION}-${VARIANT}-${SNAPSHOT}"
COPY --from=assemble /rootfs/ /
# OpenSSL, rustls-native-certs, and Go all honor SSL_CERT_FILE.
ENV PATH=/usr/local/bin:/usr/bin LANG=C.UTF-8 \
    SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt
# Numeric, so a platform can confirm it is non-root without reading /etc/passwd.
USER 10001:10001
WORKDIR /app
