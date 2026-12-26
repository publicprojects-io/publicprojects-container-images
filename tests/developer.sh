# Runs inside the developer image, from bin/test-developer.
# NO_DEBUGGER=1 skips running lldb, which cannot work under emulation.
set -eu
ok() { echo "ok - $*"; }

[ "$(id -u):$(id -g)" = 1000:1000 ]
if grep -q '^CapEff:.*[1-9a-f]' /proc/self/status; then exit 1; fi
ok "runs as $(id -un), without capabilities"

cat >hello.cpp <<'EOF'
#include <iostream>
int main() { std::cout << "hello from clang\n"; }
EOF
clang++ -g -fuse-ld=lld -o hello hello.cpp
[ "$(./hello)" = "hello from clang" ]
llvm-objdump --version >/dev/null
clangd --version >/dev/null
clang-tidy --version >/dev/null
clang-format hello.cpp >/dev/null
ok "LLVM: $(clang --version | head -n 1)"

# Debuggers cannot start a program in a Linux VM on a processor that has SME but not
# SVE, such as Apple's M4, whatever the container's settings.
no_debugger=${NO_DEBUGGER:-}
features=" $(sed -n 's/^Features.*: //p' /proc/cpuinfo | head -n 1) "
case $features in *" sme "*) case $features in *" sve "*) ;; *) no_debugger=1 ;; esac ;; esac
if [ -n "$no_debugger" ]; then
    lldb --batch -o "breakpoint set --name main" ./hello | grep -q 'hello.cpp:2'
    echo "SKIP - lldb reads the program, but this system does not let it run one"
else
    lldb --batch -o "breakpoint set --name main" -o run ./hello 2>&1 | grep -q 'stop reason = breakpoint'
    ok "lldb stops at a breakpoint"
fi

cargo new --quiet --vcs none hello-rust
(cd hello-rust && cargo clippy --quiet && cargo fmt --check && cargo run --quiet) | grep -q 'Hello, world!'
rust-analyzer --version >/dev/null
# A project can pin its toolchain and components. The image has these, so rustup adds nothing.
cat >hello-rust/rust-toolchain.toml <<EOF
[toolchain]
channel = "$(rustc --version | cut -d' ' -f2)"
components = ["clippy", "llvm-tools", "rustfmt"]
EOF
(cd hello-rust && RUSTUP_AUTO_INSTALL=0 cargo test --quiet >/dev/null)
"$(rustc --print sysroot)/lib/rustlib/$(rustc -vV | sed -n 's/^host: //p')/bin/llvm-profdata" --version >/dev/null
ok "Rust: $(rustc --version)"

echo 'const n: number = 42; console.log(n.toString());' >hello.ts
tsc --outDir out hello.ts
[ "$(node out/hello.js)" = 42 ]
echo 'const n: number = "wrong";' >wrong.ts
if tsc --noEmit wrong.ts >/dev/null; then echo "tsc missed a type error"; exit 1; fi
ok "TypeScript: $(tsc --version); Node $(node --version)"

mkdir hello-pnpm
(cd hello-pnpm && pnpm init >/dev/null && pnpm add is-number >/dev/null && [ -d node_modules/is-number ])
ok "pnpm $(pnpm --version) installs a package"

vim -es -u NONE -c 'call setline(1, "from vim")' -c 'write vim.txt' -c 'quit'
[ "$(cat vim.txt)" = "from vim" ]
ok "$(vim --version | head -n 1)"
emacs --batch --eval '(princ emacs-version)' >emacs.txt
[ -s emacs.txt ]
ok "Emacs $(cat emacs.txt)"
ok "$(vix --version | head -n 1)"

touch /work/from-container /home/developer/kept
