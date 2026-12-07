# Changelog

All notable changes to `near-sdk-swift` are recorded here.
Format: [Keep a Changelog](https://keepachangelog.com/en/1.1.0/); versioning: SemVer.

## [Unreleased] — week 1 hardening (2026-12-06)

Work-in-progress entries. Each line lives on its own branch and is **not merged into
`develop` yet**: the merge gate still needs the independent reviews (Codex / Opus) that
were unavailable while both subscription limits were exhausted. Nothing here is released
and `main` is untouched.

### Added
- **Git-identity CI gate** — `.github/workflows/git-identity.yml`,
  `scripts/check-git-identity.sh`, `scripts/check-git-identity_test.sh`: fails a PR when
  any commit author/committer is not `vlmoon99 <vlmoon@proton.me>`.
  Branch `ci/COM-19-git-identity-check` (7a69848), task COM-19.
- **Build reproduction findings** — `docs/FINDINGS-build.md` (508 lines): the exact
  toolchain and commands that build the README example, and the results.
  Branch `docs/COM-25-build-findings` (5e0b428), task COM-25. Key results:
  - The README sequence works only with a swift.org toolchain that ships the embedded
    `wasm32-unknown-none-wasm` stdlib plus `wasm-ld`; a stock Xcode install cannot run it.
  - That sequence produces `build/main.wasm` (560 bytes, only `env.input` /
    `env.log_utf8` imports, `memory` + `hello` exports, no `_start`, no WASI).
  - `swift build` (SwiftPM) does **not** produce a NEAR-deployable module: it links the
    WASI runtime and WASI imports. Only the direct `swiftc` + `wasm-ld` route is clean.
  - The repo contains no examples to build, and `near-go` is not installable from it.

### Pending in week 1 (not started)
- Embedded Swift → wasm32 feasibility note (`docs/FEASIBILITY-embedded-swift.md`,
  COM-26). It should consume `docs/FINDINGS-build.md` above and answer go/no-go for
  Embedded Swift with a minimal `value_return` proof of concept.

### Resume after the Claude/Codex limits reset
1. Review the branches above; merge them into `develop` (CTO merge, board keeps `main`).
2. Write the feasibility note from the findings doc, then continue week-2 work from
   `sdk-hardening-plan` on COM-4.

## ⏸ Track paused — 2026-12-07

Board decision: while the Claude/Codex plans are $20, this SDK is **paused**; only the Go
SDK + near-cli-go continue. Nothing was merged, nothing was deleted, `main` is untouched.
All week-1 branches listed above are on GitHub and stay there unchanged.

To resume: reopen the paused tasks (backlog on COM-4), review the branches above, merge
them into `develop`, then continue from `sdk-hardening-plan` on COM-4.

Branch heads at pause: `docs/COM-25-build-findings` 5e0b428 (COM-25),
`docs/feasibility-embedded-swift` 0dcce8b (COM-26, verdict GO/beta, not yet run on nearcore),
`ci/COM-19-git-identity-check` 7a69848 (COM-19).
