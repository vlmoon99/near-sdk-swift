# W1 — Reproducing the current `near-sdk-swift` build

- **Task:** COM-25 (parent COM-4, `sdk-hardening-plan` sections 4, 6, 8, 8a)
- **Repository:** `github.com/vlmoon99/near-sdk-swift`, commit `a40eeda` (`(init) : init project`)
- **Scope of this document:** build reproduction only. **Docs only — no code, manifest, or CI changes.**
- **Audience:** Swift lead (Engineer Claude Swift) for the Embedded Swift feasibility note.

---

## 1. Verdict

The README recipe is **correct in substance and reproducible today**, but it is **not reproducible from a stock macOS/Xcode install**. Two prerequisites are entirely implicit in the README, and one of them is a hard version constraint:

| # | Requirement | Status on a clean machine | Consequence |
|---|---|---|---|
| 1 | A Swift toolchain that ships the **embedded** `wasm32-unknown-none-wasm` stdlib | ❌ **Missing** from Xcode 27.2 / Apple Swift 6.4.2 | README step 1 fails immediately |
| 2 | `wasm-ld` (LLVM lld, wasm flavour) | ❌ **Missing** from Xcode and from the default `PATH` | README step 2 fails with `command not found` |
| 3 | `near-go` for steps 3–4 | ❌ **Missing**, and not installable from this repo | Deploy/call not verifiable here |
| 4 | Examples to build | ❌ **None exist** in the repository | "build the examples" has no referent yet |

With the two toolchain prerequisites supplied, **the README commands work exactly as written** and produce a valid NEAR-shaped wasm module:

- `build/main.wasm` — **560 bytes**, **2 imports only** (`env.input`, `env.log_utf8`), **2 exports** (`memory`, `hello`), **no `_start`**, **no WASI imports**.
- That ABI surface matches the artifacts already committed in `build/` (which are stale but semantically identical; see §9).

The important negative result: the **SwiftPM path (`swift build`) does not produce a NEAR-deployable module**, even with the embedded wasm SDK. It links the WASI runtime entry point and WASI imports. Only the README's direct `swiftc` + `wasm-ld` sequence yields the clean two-import module. This is the single most consequential finding for the hardening plan.

---

## 2. Environment actually used

| Component | Exact version / identity |
|---|---|
| OS | macOS 27.0.1, build `26A434` |
| CPU | `arm64` (Apple silicon) |
| Xcode | 27.2, build `27B52`; `xcode-select -p` → `/Applications/Xcode.app/Contents/Developer` |
| Apple Swift (default) | `Apple Swift version 6.4.2 (swiftlang-6.4.2.1.9 clang-2100.4.1.1)`, `swift-driver version 1.168.6`, target `arm64-apple-macosx27.0.0` |
| Swift Package Manager | 6.4.2 |
| `swiftly` | **not installed** (`swiftly` not on `PATH`) |
| swift.org toolchain (used for the working build) | `Apple Swift version 6.4.2 (swift-6.4.2-RELEASE)` from `swift-6.4.2-RELEASE-osx.pkg`, 1,591,283,484 bytes, SHA-256 `0a7d8489900d21dbf5f0187cb570e646a4c0226d0ddef2cbde8c7f54dfe79736` |
| swift.org wasm SDK | `swift-6.4.2-RELEASE_wasm.artifactbundle.tar.gz`, 92,765,827 bytes, SHA-256 `83baca83553f8c443cda7b84800912e6e709c3acd2e7ebf277794ca5836c0da5`; installs two SDK IDs: `swift-6.4.2-RELEASE_wasm` and `swift-6.4.2-RELEASE_wasm-embedded` |
| LLD (from swift.org toolchain) | `LLD 21.0.0 (https://github.com/swiftlang/llvm-project.git fb5f84d903a3b4e7aea15cd5666598a46f56c833)` — ships `wasm-ld`, `ld.lld`, `lld` |
| Homebrew LLD (alternative, verified working) | `Homebrew LLD 23.1.7` at `/opt/homebrew/opt/lld/bin/wasm-ld` |
| `near-go` / `near` CLI | **absent** |
| Python (used only to parse wasm sections) | 3.9.6 |

Notes on setup, for the feasibility write-up:

- The swift.org toolchain was obtained via `pkgutil --expand` + `gunzip | cpio -i` into a scratch directory (no `sudo`, nothing installed system-wide). Its `usr/bin` was prepended to `PATH` only for the build commands.
- `swift sdk install <url>` requires `--checksum`; the CLI rejects remote bundles without it. Install the downloaded tarball locally with the SHA-256 above.
- The SwiftPM-installed SDKs land in `/Users/mac/Library/org.swift.swiftpm/swift-sdks/` (not `$HOME`-relative under the runner's synthesized home).

**Critical version constraint:** the wasm SDK stdlib modules are stamped `6.4.2(5.10)/Swift version 6.4.2 (swift-6.4.2-RELEASE)`. Apple's Xcode 6.4.2 is a *different build* (`swiftlang-6.4.2.1.9`) and **cannot consume them** (see §5.2). Matching the compiler *version number* is not sufficient; the toolchain must be the swift.org `-RELEASE` build.

---

## 3. Clean-clone inventory

`git clone https://github.com/vlmoon99/near-sdk-swift.git` at `a40eeda`:

```
.gitignore
LICENSE
Package.swift
README.md
Sources/NearSDK/NearSDK.swift
build/main.wasm        (588 bytes, checked in)
build/test-wasm.o      (6,862 bytes, checked in)
```

- Branches on the remote: `main`, `develop` (both at `a40eeda`), plus `ci/COM-19-git-identity-check`.
- **No `Examples/`, no tests, no `Tests/`, no CI workflow, no `Package.resolved`, no toolchain pin** (no `.swift-version`, no `swift-tools-version` pin beyond `// swift-tools-version: 6.2`, no `Dockerfile`).
- `Package.swift` declares exactly one target: `.executableTarget(name: "NearSDK", swiftSettings: [.enableExperimentalFeature("Extern")])`. **It carries no wasm triple, no embedded mode, no SDK reference, and no linker settings** — so SwiftPM has no way to know a wasm build is intended.
- `Sources/NearSDK/NearSDK.swift` is 22 lines: two `@_extern(wasm, module: "env", ...)` declarations (`input`, `log_utf8`), one `@_expose(wasm, "hello")`/`@_cdecl("hello")` function, and a fixed 11-byte `"hello world"` payload.

---

## 4. README walkthrough, verbatim

### 4.1 Step 1 — build the object file

```bash
swiftc -target wasm32-none-wasm -enable-experimental-feature Embedded -wmo \
  -Xcc -fdeclspec -parse-as-library -enable-experimental-feature Extern -Osize \
  ./Sources/NearSDK/NearSDK.swift -c -o build/test-wasm.o
```

**On the stock Xcode 27.2 toolchain this fails**, exit code 1, with no other diagnostics:

```
<unknown>:0: error: unable to load standard library for target 'wasm32-unknown-none-wasm'
```

Cause: the Xcode toolchain ships stdlibs only for Apple platforms plus `host` and `_InternalSwiftScan`:

```
/Applications/Xcode.app/.../usr/lib/swift/
  _InternalSwiftScan apinotes appletvos appletvsimulator clang host
  iphoneos iphonesimulator maccatalyst macosx migrator pm swiftToCxx
  watchos watchsimulator xros xrsimulator
```

There is no `wasm32` directory, and none of the installed toolchains (`/Library/Developer/Toolchains` does not exist) provide one.

**With the swift.org 6.4.2-RELEASE toolchain on `PATH` the same command succeeds** (exit 0, no warnings), producing a 9,682-byte `WebAssembly (wasm) binary module version 0x1` object:

```
$ file /tmp/.../build/test-wasm.o
WebAssembly (wasm) binary module version 0x1 (MVP)
```

### 4.2 Step 2 — link the wasm

```bash
wasm-ld --no-entry ./build/test-wasm.o -o ./build/main.wasm
```

**On a clean machine this fails** (exit 127):

```
env: wasm-ld: No such file or directory
```

`wasm-ld` is neither in `/usr/bin` nor in the Xcode toolchain (`.../usr/bin` has `ld` but no `lld`/`wasm-ld`). Install it from either source; both were verified:

- `brew install lld` → `/opt/homebrew/opt/lld/bin/wasm-ld` (`Homebrew LLD 23.1.7`)
- the swift.org toolchain's own `usr/bin/wasm-ld` (`LLD 21.0.0`)

With the swift.org toolchain, the README command links cleanly (exit 0, no warnings) and yields **560 bytes**:

```
$ wasm-ld --no-entry ./build/test-wasm.o -o ./build/main.wasm
$ ls -l build/main.wasm
560 main.wasm
```

### 4.3 Step 3 — deploy

```bash
near-go deploy -id "neargocli.testnet" -n "testnet"
```

**Not verified — `near-go` is not installed** in this environment and the repo contains no installation instructions, version pin, or source. (Note also that the flag syntax `-id`/`-n` differs from the `near` CLI, which uses `--accountId`/`--nodeUrl`.) This step needs a network account and a funded testnet key, so it is out of scope for a hermetic reproduction.

### 4.4 Step 4 — call

```bash
near-go call --from neargocli.testnet --to neargocli.testnet --function hello --network testnet
```

**Not verified**, same reason as step 3.

---

## 5. `swift build` (SwiftPM) — what it does, and why it is not enough

### 5.1 Host build (no wasm SDK)

```bash
$ swift build
```

Both toolchains compile the Swift source and then **fail at link**, exit 1:

```
Undefined symbols for architecture arm64:
  "_input", referenced from:
      NearSDK.hello() -> () in NearSDK.o
  "_log_utf8", referenced from:
      closure #1 (Swift.UnsafeRawBufferPointer) -> () in NearSDK.hello() -> () in NearSDK.o
ld: symbol(s) not found for architecture arm64
error: Build failed
```

This is *expected*: the two `@_extern(wasm, module: "env")` declarations are wasm imports with no host provider. Consequences worth recording:

- `swift build` currently **cannot succeed on any host platform**; the package is effectively wasm-only but not declared as such.
- The swift.org toolchain additionally emits SDK-version warnings (`building for macOS-12.0, but linking with dylib '/usr/lib/swift/libswiftCore.dylib' which was built for newer version 13.0`), i.e. the manifest's implicit deployment target is stale.

### 5.2 Wasm SDK build with the *wrong* toolchain (Xcode 27.2 + swift.org wasm SDK)

```bash
$ swift build --swift-sdk swift-6.4.2-RELEASE_wasm-embedded
```

Compiles for `wasm32`, then fails when importing the stdlib (exit 1):

```
<unknown>:0: error: compiled module was created by a different version of the compiler '';
rebuild 'Swift' and try again: /Users/mac/Library/org.swift.swiftpm/swift-sdks/
swift-6.4.2-RELEASE_wasm.artifactbundle/.../lib/swift/embedded/Swift.swiftmodule/
wasm32-unknown-wasip1.swiftmodule
```

The empty `''` version string in the message is itself a small diagnostics bug worth noting. **Do not document "install the wasm SDK" without also documenting "use the matching swift.org toolchain"** — that is the trap.

### 5.3 Wasm SDK build with the matching toolchain (swift.org 6.4.2-RELEASE)

Both SDK flavours build successfully:

| Command | Result | Artifact |
|---|---|---|
| `swift build --swift-sdk swift-6.4.2-RELEASE_wasm-embedded` (debug) | ✅ `Build complete!` | 60,904 B, 10 imports |
| `swift build --swift-sdk swift-6.4.2-RELEASE_wasm-embedded -c release` | ✅ `Build complete!` | 45,948 B, 9 imports |
| `swift build --swift-sdk swift-6.4.2-RELEASE_wasm` (debug) | ✅ `Build complete!` | 7,423,336 B, 16 imports |
| `swift build --swift-sdk swift-6.4.2-RELEASE_wasm` (release) | ✅ `Build complete!` | 7,160,584 B, 16 imports |

(artifacts under `.build/out/Products/{Debug,Release}-webassembly-wasm32/NearSDK.wasm`; debug runs also emit a benign `clang: warning: argument unused during compilation: '-rdynamic'`.)

**But the resulting modules are not NEAR-deployable.** Embedded/release module imports:

```
env.input                              (i64) -> ()
env.log_utf8                           (i64, i64) -> ()
wasi_snapshot_preview1.args_get
wasi_snapshot_preview1.args_sizes_get
wasi_snapshot_preview1.fd_close
wasi_snapshot_preview1.fd_fdstat_get
wasi_snapshot_preview1.fd_seek
wasi_snapshot_preview1.fd_write
wasi_snapshot_preview1.proc_exit
```

Exports: `memory`, **`_start`**, `hello`. The WASI (non-embedded) build adds `environ_get`, `environ_sizes_get`, `fd_prestat_get`, `fd_prestat_dir_name`, `fd_read`, `path_open`, `random_get` (16 imports total) and is ~7 MB.

`-Xlinker --no-entry` **does not help**: exit 0 and `Build complete!`, but the module still imports the 9 WASI functions and still exports `_start` (45,930 B). `_start` is emitted by the executable target's own entry point, not by the linker flag, and the `wasip1` platform stdlib pulls the WASI imports in.

**Conclusion:** for NEAR, the module must stay at the README's direct-`swiftc` granularity — a bare object with no WASI platform runtime — until the manifest is given an explicit "wasm library, no entry point, no POSIX" configuration. See §11.

---

## 6. The module produced by the README recipe

Canonical run: README step 1 + step 2 unchanged, output `./build/main.wasm`, swift.org 6.4.2-RELEASE + its `wasm-ld` 21.0.0.

### 6.1 Imports (complete list)

| Module | Name | Type | Meaning |
|---|---|---|---|
| `env` | `input` | `(i64) -> ()` | NEAR host fn; called with register id `UInt64.max - 2` (`i64.const -3`) |
| `env` | `log_utf8` | `(i64, i64) -> ()` | NEAR host fn; called with `(len=11, ptr)` |

**Exactly two imports. No `wasi_snapshot_preview1`, no `env.memory`, no `__indirect_function_table` import.**

### 6.2 Exports (complete list)

| Kind | Name | Type / index |
|---|---|---|
| memory | `memory` | defined, index 0, **initial 2 pages (128 KiB), no max** |
| func | `hello` | `() -> ()`, index 2 |

No `_start`, no `_initialize`, no `__wasm_call_ctors` export. Defined functions: 3 (`hello` thunk → `$e4main5helloyyF` → `_swift_exceptionPersonality`), of which only `hello` is exported.

Disassembly of the exported entry (trimmed):

```
<hello>:
  local.get 0
  local.get 0
  call 3                 ; → $e4main5helloyyF
  end
<$e4main5helloyyF>:
  i64.const -3           ; UInt64.max - 2  (atomicOpRegister)
  call 0                 ; env.input
  i64.const 11           ; length
  global.get 1
  i32.const 1024
  i32.add
  i32.const 16
  i32.add
  i64.extend_i32_u
  call 1                 ; env.log_utf8
  end
<_swift_exceptionPersonality>:
  unreachable
  end
```

So `hello()` calls `input(max-2)` then `log_utf8(11, ptr)` where `ptr` is the statically-initialized `"hello world"` buffer at data-segment offset `__memory_base + 1024 + 16`. The payload is present verbatim in the data segment (`68 65 6c 6c 6f 20 77 6f 72 6c 64`).

### 6.3 Declared `target_features`

Both the README-path module and every SwiftPM-built module declare the same eight features:

```
+bulk-memory, +bulk-memory-opt, +call-indirect-overlong,
+multivalue, +mutable-globals, +nontrapping-fptoint,
+reference-types, +sign-ext
```

**Action item for the runtime side:** confirm that NEAR's wasm engine accepts this exact feature set (`nontrapping-fptoint`, `bulk-memory`, `call-indirect-overlong` and `reference-types` are the ones most likely to be rejected by older/pinned engines). If any are unsupported, the build needs explicit `-Xclang-linker -mno-...`/`--no-...` feature suppression — that is a W2 decision, not something the README covers. The committed artifact declares only four (`multivalue`, `mutable-globals`, `reference-types`, `sign-ext`), i.e. it was produced by an older toolchain (§9).

### 6.4 Size

| Variant (output named `main.wasm`) | Size |
|---|---|
| README path, `-Osize` | 560 B |
| README path, `-O` | 560 B |
| README path with `-Onone` | **does not link** (see §7) |
| committed `build/main.wasm` (older toolchain) | 588 B |

The 2–5 byte spread between otherwise identical builds comes from the output file name being recorded in the custom `name` section, not from code differences (verified: with the output name fixed, three compiles of the same source all produce 557 bytes; see §8).

---

## 7. Optimization-level trap: `-Onone` compiles but cannot link

`-Onone` (the SwiftPM *debug* default) compiles fine (exit 0) but `wasm-ld` then fails:

```
wasm-ld: error: /tmp/.../onone.o: undefined symbol: __stack_chk_guard
wasm-ld: error: /tmp/.../onone.o: undefined symbol: __stack_chk_fail
wasm-ld: error: /tmp/.../onone.o: undefined symbol: putchar
wasm-ld: error: /tmp/.../onone.o: undefined symbol: free
wasm-ld: error: /tmp/.../onone.o: undefined symbol: posix_memalign
```

`-O` and `-Osize` both link cleanly. Practical rule: **any CI or developer build of this package must use `-O`/`-Osize`, or supply the missing libc/builtins objects.** This is also why the README's `-Osize` is load-bearing rather than cosmetic, and why a naive "build the package in debug" CI job would produce a *different* (and broken) result from the README.

---

## 8. Determinism / reproducibility

- **Not byte-reproducible.** Compiling the same source twice with identical flags yields `.o` files that differ in **21 bytes** inside the wasm `linking` custom section. After linking, the difference lands in the `DATA` segment as a 16-byte blob (the Swift module hash), at data offset `0xdc`:
  ```
  000000d4: 6c64 0041 9b08 0b10 9076 1a17 b562 a0d6   ld.A.....v...b..
  000000e4: 1e5c 9436 8015 4960                       .\.6..I`
  ```
  Three compiles → three different SHA-256 values for the final module, with equal size.
- **Output file name is embedded.** The custom `name` section records the output file name, so `-o x.wasm` vs `-o build-out.wasm` changes the module size by the length difference. Linking the *same* `.o` twice is byte-identical apart from that name.
- **Practical impact:** a CI check that hashes `main.wasm` will be flaky. Compare imports/exports/feature-set instead of bytes, or pin with `SOURCE_DATE_EPOCH`-style toolchain support when Swift provides it.

---

## 9. The checked-in `build/` artifacts are stale

`build/test-wasm.o` (6,862 B) and `build/main.wasm` (588 B) are committed despite `.gitignore` listing only `/.build`, `/Packages`, etc. Compared to a fresh build from the same source:

| Property | committed `build/main.wasm` | fresh build (this report) |
|---|---|---|
| Size | 588 B | 560 B |
| Compiler object size | 6,862 B | 9,682 B |
| Imports | `env.input (i64)->()`, `env.log_utf8 (i64,i64)->()` | identical |
| Exports | `memory`, `hello ()->()` | identical |
| `target_features` | 4 (`multivalue`, `mutable-globals`, `reference-types`, `sign-ext`) | 8 (adds `bulk-memory`, `bulk-memory-opt`, `call-indirect-overlong`, `nontrapping-fptoint`) |
| Byte-identical to fresh build? | **no** (494 differing bytes / truncated at 560) | — |

Two useful conclusions: (a) the intended ABI has been stable across toolchain generations — the import/export surface is unchanged; (b) the checked-in binaries are **evidence of an older toolchain**, so they should not be used as the reference artifact. Recommend removing `build/` from version control (or documenting its provenance) and treating the README commands as the only source of truth.

---

## 10. Gaps against the task brief

| Brief item | Status |
|---|---|
| "follow the README to build the package" | ✅ reproducible with prerequisites from §2; `swift build` itself fails on host by design (§5.1) |
| "and examples" | ❌ **no examples exist** in the repo — nothing to build |
| "record exact Swift toolchain/Xcode/swiftly versions" | ✅ §2 |
| "commands, full error output" | ✅ §4–§7, Appendix B |
| "what works and what fails" | ✅ §1, §4, §5, §7 |
| "whether a wasm is produced" | ✅ yes, 560 B via README path; SwiftPM wasm builds also succeed but are NEAR-incompatible (§5.3) |
| "what its imports are" | ✅ §6.1 (exhaustive) |

Notable absences in the repo, relevant to sections 6/8 of the plan: no tests, no CI workflow, no `Examples/`, no toolchain pin, no `Package.resolved`, no contract-interaction harness, no `near-go` pin or install docs, no `build/` provenance.

---

## 11. Implications for `sdk-hardening-plan` (§4, §6, §8, §8a)

Concrete, ordered, and each tied to evidence above.

1. **Document the toolchain, or the repo is unbuildable.** Add to the README: required swift.org toolchain build (`swift-6.4.2-RELEASE`, SHA-256 pinned) and required `wasm-ld`. State explicitly that **Xcode's Swift is not sufficient** and that a matching `-RELEASE` toolchain is required for the wasm SDK (§2, §5.2). Prefer `swiftly` + a pinned `.swift-version`/toolchain manifest over "download a 1.6 GB pkg".
2. **Make the wasm build a declared, first-class command.** Today the only working path is a hand-written `swiftc` line in the README. Either (a) add a `Makefile`/`scripts/build-wasm.sh` invoking that exact line, or (b) encode it in `Package.swift` (plugin or explicit linker settings) once a library-only, no-entry-point wasm configuration exists. Section 4 of the plan should treat "manifest cannot express the wasm target" as a finding, not an oversight.
3. **Do not adopt `swift build --swift-sdk ...-embedded` as the contract build yet.** It builds, but emits 9 WASI imports and `_start`; `-Xlinker --no-entry` does not remove either (§5.3). Adopting it without a fix would ship a module NEAR cannot deploy. A wrapper step that links the bare `.o` with `wasm-ld --no-entry` is the currently-correct shape.
4. **Pin the artifact contract, not the bytes.** Assert on the import allow-list (`env.input`, `env.log_utf8` only), the export set (`memory`, declared methods), absence of `_start`/WASI, and the `target_features` set. Byte hashing is not stable (§8).
5. **Verify the eight declared `target_features` against NEAR's engine** before freezing the toolchain (§6.3). This is the highest-risk unknown in the whole recipe and belongs in the Embedded Swift feasibility note.
6. **Enforce `-O`/`-Osize`.** `-Onone` links to undefined `__stack_chk_guard`/`putchar`/`free`/`posix_memalign` (§7). Any future CI matrix must not include an unqualified debug build of the wasm target.
7. **Fix the package metadata**: the manifest targets macOS 12.0 implicitly and emits SDK-mismatch warnings with the swift.org toolchain (§5.1); the package is an executable but is consumed as a wasm library; `Extern` is enabled globally rather than scoped to the wasm target.
8. **Remove or document `build/`** (§9) and add `Examples/` + at least one smoke test so "build the examples" becomes meaningful (§10).

---

## Appendix A — Toolchain provenance and setup, exactly as performed

```bash
# 1. wasm SDK (92,765,827 B)
curl -sSL -o wasm-sdk.tar.gz \
  https://download.swift.org/swift-6.4.2-release/wasm-sdk/swift-6.4.2-RELEASE/swift-6.4.2-RELEASE_wasm.artifactbundle.tar.gz
shasum -a 256 wasm-sdk.tar.gz
# 83baca83553f8c443cda7b84800912e6e709c3acd2e7ebf277794ca5836c0da5
swift sdk install ./wasm-sdk.tar.gz --checksum 83baca83553f8c443cda7b84800912e6e709c3acd2e7ebf277794ca5836c0da5
swift sdk list     # → swift-6.4.2-RELEASE_wasm, swift-6.4.2-RELEASE_wasm-embedded

# 2. matching compiler (1,591,283,484 B) — extracted, not system-installed
curl -sSL -o swift-6.4.2.pkg \
  https://download.swift.org/swift-6.4.2-release/xcode/swift-6.4.2-RELEASE/swift-6.4.2-RELEASE-osx.pkg
shasum -a 256 swift-6.4.2.pkg
# 0a7d8489900d21dbf5f0187cb570e646a4c0226d0ddef2cbde8c7f54dfe79736
pkgutil --expand swift-6.4.2.pkg expanded
mkdir -p tc && (cd tc && gunzip -c ../expanded/swift-6.4.2-RELEASE-osx-package.pkg/Payload | cpio -i)
./tc/usr/bin/swiftc -version
# Apple Swift version 6.4.2 (swift-6.4.2-RELEASE), target arm64-apple-macosx27.0.0

# 3. lld (alternative to the toolchain's own wasm-ld)
brew install lld      # → /opt/homebrew/opt/lld/bin/wasm-ld  (Homebrew LLD 23.1.7)
```

## Appendix B — Raw outputs (verbatim excerpts)

Stock Xcode toolchain, README step 1:

```
$ swiftc -target wasm32-none-wasm -enable-experimental-feature Embedded -wmo -Xcc -fdeclspec \
    -parse-as-library -enable-experimental-feature Extern -Osize ./Sources/NearSDK/NearSDK.swift \
    -c -o build/test-wasm.o
<unknown>:0: error: unable to load standard library for target 'wasm32-unknown-none-wasm'
# exit 1
```

Stock environment, README step 2:

```
$ wasm-ld --no-entry ./build/test-wasm.o -o ./build/main.wasm
env: wasm-ld: No such file or directory
# exit 127
```

swift.org 6.4.2-RELEASE, README steps 1+2 (no warnings, no errors):

```
$ swiftc ... -Osize ./Sources/NearSDK/NearSDK.swift -c -o build/test-wasm.o   # exit 0
$ file build/test-wasm.o
WebAssembly (wasm) binary module version 0x1 (MVP)
$ wasm-ld --no-entry ./build/test-wasm.o -o ./build/main.wasm                 # exit 0
$ ls -l build/main.wasm
560 build/main.wasm
```

Xcode 27.2 + swift.org wasm SDK (mismatched compiler):

```
$ swift build --swift-sdk swift-6.4.2-RELEASE_wasm-embedded
<unknown>:0: error: compiled module was created by a different version of the compiler '';
rebuild 'Swift' and try again: /Users/mac/Library/org.swift.swiftpm/swift-sdks/
swift-6.4.2-RELEASE_wasm.artifactbundle/swift-6.4.2-RELEASE_wasm/wasm32-unknown-wasip1/
swift.xctoolchain/usr/lib/swift/embedded/Swift.swiftmodule/wasm32-unknown-wasip1.swiftmodule
# exit 1
```

swift.org 6.4.2-RELEASE, `swift build --swift-sdk swift-6.4.2-RELEASE_wasm-embedded -c release`:

```
Building for production...
[Computing dependencies]
[Planning deferred tasks]
[18 / 20] NearSDK-product
[20 / 20] NearSDK-product
Build complete! (3,94 sec)
```

(the corresponding debug build prints an extra `clang: warning: argument unused during compilation: '-rdynamic'` before `Build complete! (4,68 sec)`. Artifact sizes: debug 60,904 B → `Debug-webassembly-wasm32/`, release 45,948 B → `Release-webassembly-wasm32/`.)

Module shape of that artifact (parsed from the wasm section table):

```
IMPORTS: 9   (env.input, env.log_utf8 + 7 × wasi_snapshot_preview1.*)
EXPORTS: 3   memory, _start, hello
defined functions: 42 ; memory: initial 3 pages (192 KiB) ; +8 target features
```

README-path module shape:

```
IMPORTS: 2   (env.input (i64)->(), env.log_utf8 (i64,i64)->())
EXPORTS: 2   memory, hello ()->()
defined functions: 3 ; memory: initial 2 pages (128 KiB) ; +8 target features
```

`-Onone` link failure:

```
wasm-ld: error: /tmp/.../onone.o: undefined symbol: __stack_chk_guard
wasm-ld: error: /tmp/.../onone.o: undefined symbol: __stack_chk_fail
wasm-ld: error: /tmp/.../onone.o: undefined symbol: putchar
wasm-ld: error: /tmp/.../onone.o: undefined symbol: free
wasm-ld: error: /tmp/.../onone.o: undefined symbol: posix_memalign
```

## Appendix C — Reproducing this report

```bash
git clone https://github.com/vlmoon99/near-sdk-swift.git && cd near-sdk-swift
git log --oneline -1                       # a40eeda (init) : init project

export PATH="<swift-6.4.2-RELEASE>/usr/bin:$PATH"

# README path (the only NEAR-shaped build)
swiftc -target wasm32-none-wasm -enable-experimental-feature Embedded -wmo \
  -Xcc -fdeclspec -parse-as-library -enable-experimental-feature Extern -Osize \
  ./Sources/NearSDK/NearSDK.swift -c -o build/test-wasm.o
wasm-ld --no-entry ./build/test-wasm.o -o build/main.wasm

# inspect
llvm-objdump -h build/main.wasm            # sections (wasm support in llvm-objdump)
wasm-objdump -x build/main.wasm            # optional; wabt, if available
```

To list imports exhaustively without extra tooling, parse the `IMPORT` (id 2) section of the wasm binary; the two expected entries are `env.input` and `env.log_utf8`.
