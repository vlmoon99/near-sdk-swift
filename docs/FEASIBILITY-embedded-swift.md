# Feasibility: Embedded Swift → wasm32 for NEAR contracts

Status: **GO (beta)**. Measured on 2026-12-06 on macOS 27 (arm64).
The SDK stays labelled **beta** until it passes the sandbox tests.

**Question.** Can Swift compile to a wasm32 module whose only imports are the
NEAR host functions in `env`, with no WASI, built by SwiftPM alone?

**Answer.** Yes. A SwiftPM build of the proof of concept in
[`poc/value-return`](../poc/value-return) gives a 2,761-byte module that imports
only `env.input`, `env.register_len`, `env.read_register` and `env.value_return`
and exports `memory` and `hello`. It returns the right value in a mock NEAR host.
It has **not** run on nearcore yet. That is the first follow-up, and the main
open risk.

## 1. Toolchain

| Toolchain | Embedded wasm stdlib | `wasm-ld` | Result |
|---|---|---|---|
| Xcode / Apple Swift 6.4.2 (`swiftlang-6.4.2.1.9`) | no | no | `error: unable to load standard library for target 'wasm32-unknown-none-wasm'` |
| swift.org **6.4.3-RELEASE** (2026-11-19), macOS pkg | yes: `usr/lib/swift/embedded/wasm32-unknown-none-wasm` | yes | **works** |
| swift.org 6.4.3 Wasm SDK (`swift-6.4.3-RELEASE_wasm-embedded`, sha256 `5f24408d…4b12`) | yes, but for `wasm32-unknown-wasip1` | – | builds, but adds WASI imports (section 3) |

- Xcode's toolchain **cannot** build Swift contracts. Developers need a swift.org
  toolchain. Pin it: Docker `swift:6.4.3-noble` on Linux, the same version via
  `swiftly` on macOS.
- No Swift SDK artifact bundle is needed. The `wasm32-unknown-none-wasm` stdlib
  ships inside the toolchain.
- Embedded Swift is still behind `-enable-experimental-feature Embedded`, and
  `@_extern`/`@_expose` behind `Extern`. Both can change between minor versions,
  which is one more reason to pin one exact version.

## 2. Target triple: `wasm32-unknown-none-wasm`, not `wasip1`

`-target wasm32-none-wasm`, as in the current README, normalises to
`wasm32-unknown-none-wasm`: no OS and no libc. This is the right triple.

The official Embedded Wasm SDK targets `wasm32-unknown-wasip1` and links
wasi-libc and `crt1.o`. Even for a contract that never calls WASI, the output
has `_start` and 7 imports from `wasi_snapshot_preview1` (`args_get`,
`args_sizes_get`, `fd_close`, `fd_fdstat_get`, `fd_seek`, `fd_write`,
`proc_exit`): 41,816 bytes for a one-method contract. NEAR cannot link these, so
**the SDK must not use the wasip1 SDK.**

## 3. What a contract needs at link time

On `wasm32-unknown-none-wasm` nothing comes for free. I found these symbols by
linking probes with no runtime and reading the `wasm-ld` errors:

| Symbol | Needed when | Fix |
|---|---|---|
| `posix_memalign`, `free` | any heap allocation (`Array` of run-time size, `String`, classes) | bump allocator in C, ~20 lines; `free` is a no-op because every NEAR call starts a fresh instance |
| `memcpy`, `memset` (+ `memmove`, `memcmp`) | `String` and array copies | byte loops in C, built with `-fno-builtin` |
| `__stack_chk_guard`, `__stack_chk_fail` | on by default | `-Xfrontend -disable-stack-protector` |
| `putchar` | `print(...)`, `fatalError("msg")` | not in the PoC. The SDK should buffer `putchar` and send it to `log_utf8` / `panic_utf8` |

All of these fit in one small C target, [`NearRuntime/runtime.c`](../poc/value-return/Sources/NearRuntime/runtime.c),
with no dependencies. Code that does not allocate, like the current README
sample, needs none of it: `-Osize` puts constant arrays on the stack.

## 4. CPU features: build for `mvp`

With default flags, LLVM marks the module with
`+bulk-memory +bulk-memory-opt +call-indirect-overlong +multivalue
+mutable-globals +nontrapping-fptoint +reference-types +sign-ext`.
nearcore's preparation step only accepts a near-MVP feature set. Rust hit the
same problem when LLVM changed its defaults (Rust ≥ 1.82), and NEAR's tooling
now builds Rust contracts for `mvp`. With
`-target-cpu mvp -Xcc -mcpu=mvp`, and the C runtime built with `-mcpu=mvp`, the
features drop to `+mutable-globals` only (the stack pointer global). **To
verify in the sandbox:** that nearcore accepts this output (follow-up S1).

## 5. Exporting entry points

Both work and need no glue code:

```swift
@_extern(wasm, module: "env", name: "value_return")  // import from env
@_extern(c)
func value_return(_ valueLen: UInt64, _ valuePtr: UInt64)

@_expose(wasm, "hello")   // wasm export, no wasm-ld --export flag needed
@_cdecl("hello")          // C ABI, () -> ()
func hello() { ... }
```

- Every NEAR host function takes and returns `u64`. Pointers are passed as
  `UInt64(UInt(bitPattern: ptr))`. The existing README sample already has the
  right argument order for `log_utf8(len, ptr)`.
- `wasm-ld --no-entry` gives a library-style module with no `_start`, and
  `memory` is exported by default.

## 6. SwiftPM-only build (no manual `swiftc` / `wasm-ld`)

Works with a 15-line [`toolset.json`](../poc/value-return/toolset.json) and one
command:

```sh
cd poc/value-return
swift build -c release --build-system native \
  --triple wasm32-unknown-none-wasm --toolset toolset.json
node ../../scripts/mock-near-run.mjs \
  .build/wasm32-unknown-none-wasm/release/ValueReturn.wasm hello NEAR
# size 2761 bytes; imports: env.input env.register_len env.read_register env.value_return
# {"method":"hello","returned":"hello, NEAR","logs":[]}
```

The flags that matter: `-Xclang-linker -nostdlib` (no `crt1.o`, `-lc` or
compiler-rt), `--no-entry` and `--strip-all` for the linker, plus the flags
from sections 3 and 4. Two clean builds gave the same hash
(`61fc0bab…c6af2`).

**Risk:** SwiftPM 6.4's default build system (`swiftbuild`) passes Darwin `ld64`
flags (`-reproducible`, `-filelist`, …) to `wasm-ld` and fails on macOS. Only
`--build-system native` works, and it now prints a deprecation warning. On Linux
in Docker this is untested (follow-up S2). If `native` is removed before
`swiftbuild` supports this, the fallback is a SwiftPM command plugin that runs
`swiftc` and `wasm-ld`.

## 7. Size

| Module (stripped, `-Osize`, mvp) | Bytes |
|---|---:|
| `hello` returning a `StaticString` (no heap) | 205 |
| Current README sample (`log_utf8`, not stripped) | 564 |
| PoC `hello`: input → heap `[UInt8]` → `value_return` | 2,761 |
| Same, with the prefix from `Array("hello, ".utf8)` | 12,536 |
| `String` interpolation of a `UInt64` | 27,273 |
| One method built with the wasip1 Embedded SDK (rejected) | 41,816 |

Plain Swift without heavy use of `String` is very small. `String` pulls in
Unicode tables and formatting code, roughly 10–25 KB. **The JSON helper and
host bindings must work on `[UInt8]` / `StaticString`, not `String`.** NEAR's
contract size limit is far away (MBs), but size affects deploy cost.

## 8. Known limits of Embedded Swift

- **No `Codable`, no `Mirror`/reflection:** JSON must be a small hand-written
  byte-level helper, with macros generating the per-type code.
- **Limited existentials (`any P`), untyped `throws` not allowed:** use
  generics and typed throws (`throws(MyError)`) in the public API.
- **Generics are always specialised:** generic-heavy code can grow the binary.
  Watch size in CI.
- **Traps have no message:** overflow, bounds checks and `!` compile to
  `unreachable`, which NEAR reports as a bare wasm trap. The SDK needs a
  `requireOrPanic`-style helper that calls `panic_utf8`.
- **Experimental flags:** `Embedded` and `Extern` are not stable language
  features. Pin the toolchain and re-check on every upgrade.
- **Macros** (swift-syntax) run on the host at build time, so a macro-based
  contract API is possible. swift-syntax is a large build-time dependency;
  decide between macros and a tiny codegen in week 3.
- No concurrency, Foundation or `print` without `putchar`. None of these is
  needed for contracts.

## 9. Go / no-go

**GO, labelled beta**, on these conditions:

1. Pinned swift.org 6.4.3 toolchain in Docker; Xcode is unsupported.
2. Triple `wasm32-unknown-none-wasm`, never the wasip1 SDK.
3. A small C `NearRuntime` target (allocator, mem*, `putchar`) and the flags in
   `toolset.json`, built by SwiftPM.
4. CI fails if any import is outside `env` (`scripts/mock-near-run.mjs` does
   this check today).

| Risk | Likelihood | Impact | Mitigation |
|---|---|---|---|
| nearcore rejects the module (features, memory, start section) | low–medium | high | S1: deploy the PoC to near-sandbox first, before building more |
| `--build-system native` removed or broken | medium | medium | pin SwiftPM; keep a plugin fallback (S2) |
| Experimental feature flags change in a toolchain update | medium | medium | one pinned version; upgrade only with a green sandbox run |
| Bump allocator runs out of memory on long calls | low | medium | memory grows up to NEAR's limit; add an allocator test with large inputs |
| `String` use bloats contracts | high if unguarded | low | byte-level APIs; size budget check in CI |

## 10. How this was measured

- macOS 27, arm64. swift.org toolchain unpacked with
  `pkgutil --expand-full swift-6.4.3-RELEASE-osx.pkg` (no install needed).
- Imports were read from the binaries with `WebAssembly.Module.imports`.
  Behaviour was checked with `scripts/mock-near-run.mjs` on Node 24: a mock of
  `input`, `register_len`, `read_register`, `value_return` and `log_utf8`.
- The committed `build/main.wasm` (588 bytes, imports `env.input` and
  `env.log_utf8`) matches what 6.4.3 produces from the README commands. Build
  outputs should not be in git, though; removing them is follow-up S4.
- The sibling build reproduction (COM-25, `docs/FINDINGS-build.md`, branch
  `docs/COM-25-build-findings`) agrees on the toolchain gap (Xcode has no
  wasm stdlib and no `wasm-ld`), the 8 default CPU features and the clean
  README-path module (560 bytes with swift.org 6.4.2). It reports that
  `swift build` is **not** usable, because it tried the `wasm-embedded`
  Swift SDK, which targets `wasip1` and adds `_start` plus WASI imports.
  This note agrees about that SDK (section 2). The SwiftPM build in section 6
  avoids it: it uses the toolchain's own `wasm32-unknown-none-wasm` stdlib
  through `--triple` and `toolset.json`, with no Swift SDK installed. COM-25
  used 6.4.2-RELEASE and this note used 6.4.3-RELEASE; both work, and the
  SDK should pin one (proposed: 6.4.3).
