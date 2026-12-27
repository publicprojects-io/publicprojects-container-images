# publicprojects-container-images

Container images for Debian 13.8 and Ubuntu 26.10: small high-security ones to ship, and
larger ones to develop in.

| Image | Use | Contents |
| --- | --- | --- |
| `high-security-debian-13.8-runtime` | Ship this | Only the libraries a program needs |
| `high-security-debian-13.8-builder` | Compile in this | C and Rust toolchains |
| `developer-debian-13.8` | Work in this | LLVM, Rust, Node, TypeScript, pnpm, Vim, Emacs, Vix |
| `high-security-ubuntu-26.10-runtime` | Ship this | As above |
| `high-security-ubuntu-26.10-builder` | Compile in this | As above |
| `developer-ubuntu-26.10` | Work in this | As above |

The builds put them under `localhost/`. They are built and tested with Podman, for arm64
and amd64. They use the standard OCI format, so other container tools should run them
too, but that has not been tested.

**Debian or Ubuntu:** choose Debian unless you need newer packages. Ubuntu 26.10 is a
short-term release that Ubuntu supports only until July 2027.

## High-security images

The runtime images have no shell, no package manager, and no programs at all. They
run as user 10001. Choose the smallest tag that works:

| Runtime tag | Contents |
| --- | --- |
| `base` | glibc, libgcc, CA certificates, time zones. About 6 MB. |
| `openssl` | `base` plus OpenSSL: version 3 on Debian, version 4 on Ubuntu. About 15 MB. |
| `libpq` | `openssl` plus the PostgreSQL C client. About 18 MB. |

| Builder tag | Contents |
| --- | --- |
| `c` | gcc, make, git, and the OpenSSL and libpq headers |
| `rust` | `c` plus a pinned Rust toolchain |

A Rust service that uses rustls and sqlx needs only `base`. Run `ldd` on your program to
see what it links, because many Containerfiles install libraries that nothing uses. Build
and ship on the same distribution.

## Start

You need Podman. `bin/scan` and `bin/release` also need Trivy and jq.

```sh
bin/build
bin/test
bin/test-developer
bin/scan
```

Every command works on Debian unless you set `DISTRO`:

```sh
DISTRO=ubuntu-26.10 bin/build
```

## Develop in a container

Go to your project and open a shell in the developer image:

```sh
cd ~/my-project
~/publicprojects-container-images/bin/develop
```

Your project is at `/work`, and the files you create there belong to you. The container's
home directory is kept in a volume, so shell history, settings, and downloaded crates
last. The container cannot see your SSH keys or your own home directory, so run
`git push` outside it.

To reach a development server, publish its port, and have the server listen on
`0.0.0.0` inside the container:

```sh
DEVELOP_OPTIONS="--publish 127.0.0.1:3000:3000" bin/develop
```

There is no `sudo`. To add a system package, build your own image on top:

```Dockerfile
FROM localhost/developer-debian-13.8
USER root
RUN apt-get update && apt-get install -y sqlite3
USER 1000:1000
```

On a Mac with an M4 or a later chip, `lldb` and `gdb` cannot run a program in any Linux
container, because Linux debuggers do not yet support those chips. Debug on macOS instead.

This image is for convenience, not high security: it has compilers, a package manager,
and hundreds of packages, and `bin/scan` does not cover it. Do not ship it.

## Use the high-security images in a project

```Dockerfile
FROM localhost/high-security-debian-13.8-builder:rust AS build
WORKDIR /src
COPY . .
RUN cargo build --release --locked

FROM localhost/high-security-debian-13.8-runtime:base
COPY --from=build /src/target/release/server /app/server
COPY --from=build /src/Cargo.lock /usr/share/doc/server/Cargo.lock
RUN ["/app/server", "--version"]
ENTRYPOINT ["/app/server"]
```

The `Cargo.lock` line lets scanners see the crates inside your program. The `RUN` line
starts the program once, so that a missing library fails the build and not the
deployment. It needs no shell, but your program needs a `--version` option.

```sh
podman build --pull=never --tag my-app .
bin/scan localhost/my-app
bin/run --publish 127.0.0.1:8080:8080 localhost/my-app
```

An image cannot enforce how it is run, so the run settings matter as much as the
image. `bin/run` applies them, and `examples/rust/` has the same settings for Compose
and for systemd (Quadlet).

| Setting | Effect |
| --- | --- |
| `--network=none` | No network, unless you pass `--network` or `--publish` |
| `--read-only`, small `noexec` `/tmp` | An intruder cannot save and run a program |
| `--cap-drop=all`, `no-new-privileges` | No route to root privileges |
| `--userns=auto` | Each container gets its own user IDs, separate from other containers |
| Memory, CPU, and process limits | One container cannot starve the others |

### What to expect when you move a project over

- **Health checks:** there is no `curl` or shell. Give your program a `health` command,
  as `examples/rust/src/main.rs` does. Podman's default image format drops the
  `HEALTHCHECK` instruction, so set the check in Compose, Quadlet, or `podman run`.
- **Stopping:** process 1 ignores SIGTERM unless it handles it. Handle it, or pass `--init`.
- **Volumes:** add `:U`, as in `--volume my-data:/data:U`, so user 10001 can write to them.
- **Compose:** keep `in_pod: false`. Without it, podman-compose silently ignores
  `userns_mode: auto`.
- **Debugging:** there is nothing to `exec` into. Share the container's namespaces instead:
  `podman run --rm -it --pid=container:NAME --network=container:NAME localhost/high-security-debian-13.8-builder:c bash`
- **Character sets:** glibc's `gconv` modules are removed, so `iconv` handles only
  built-in encodings such as UTF-8.
- **Another library:** add a file such as `debian-13/packages/sqlite.list`, then run
  `VARIANTS=sqlite bin/update SNAPSHOT` with the current snapshot, and
  `VARIANTS=sqlite bin/build`. The build stops if a needed library is missing.

## Security updates

The images change only when you change them, so **security fixes arrive only when you run
`bin/update`**. Do it at least weekly, and when `bin/scan` reports a fixable finding:

```sh
bin/update
git diff
bin/build && bin/test && bin/scan
```

Repeat with `DISTRO=ubuntu-26.10` for Ubuntu. Then rebuild the projects that use the images,
and scan each one with `bin/scan IMAGE`. `git diff` shows each package that
changed, by version and checksum. Update Rust, Node, and Vix by editing
the `ARG` lines in `Containerfile`, and pnpm and TypeScript in `developer/`.

The image names include Debian's point release. When Debian 13.9 arrives, `bin/update`
changes the names here, and you change the `FROM` lines in your projects.

`bin/scan` fails on a high or critical finding that has a fix, on anything in CISA's list
of known exploited vulnerabilities, and if the scanner missed a package. It lists high
and critical findings without a fix so that you can review them.

## Release

```sh
SIGNING_KEY=~/.ssh/my-release-key bin/release
bin/verify-release dist/release/debian-13 allowed_signers me@example.org
```

A release is a directory of image archives, software bills of materials (SBOMs), build
provenance, and one SSH signature that covers them all. It needs no registry.

## Where everything comes from

| Source | Provides | How it is checked | Replacement |
| --- | --- | --- | --- |
| registry.fedoraproject.org | Tools stage only | Digest | Any image with apt, debootstrap, and the archive keys |
| Fedora package mirrors | apt, debootstrap, the archive keys | Fedora's signatures; versions are not pinned | As above |
| snapshot.debian.org | Every file in the Debian runtimes | Debian's signatures, then `debian-13/locks/` | Any Debian mirror that has the same packages |
| snapshot.ubuntu.com | Every file in the Ubuntu runtimes | Ubuntu's signatures, then `ubuntu-26.10/locks/` | Any Ubuntu mirror that has the same packages |
| static.rust-lang.org | Rust toolchain | Checksum for rustup, which checks the rest over HTTPS | Debian's `rustc` package |
| nodejs.org | Node, developer images only | Checksum | The distribution's `nodejs` package |
| registry.npmjs.org | pnpm and TypeScript, developer images only | Checksums in `developer/package-lock.json` | Any npm mirror |
| github.com | Vix, developer images only | Checksum | Build it from source |
| ghcr.io | Trivy's database | HTTPS | Set `TRIVY_DB_REPOSITORY` in `bin/scan` |
| cisa.gov | Known exploited vulnerabilities | HTTPS | Any copy of the same file |

Docker and Google are not used. Trivy would fetch its database from a Google mirror by
default, so `bin/scan` names a different source.

The same inputs give the same runtime image ID, so you can check a release by rebuilding it and
comparing `podman image inspect --format '{{.Id}}' IMAGE`. Compare IDs, not digests:
saving an image compresses its layers, which changes the digest.

## Limits

- Containers share the host's kernel. For hostile code, use a virtual machine.
- The builder and developer images contain compilers and a shell. Do not ship them.
- Findings that Debian or Ubuntu has not fixed remain. The `libpq` image has the most, because the
  PostgreSQL client brings in Kerberos and LDAP.

## License

MIT, Apache-2.0, BSD-3-Clause, GPL-2.0-only, GPL-3.0-only, OGL-UK-3.0, or CC-BY-SA-4.0,
at your choice. See [LICENSE.md](LICENSE.md). The software inside the images keeps its own
licenses.
