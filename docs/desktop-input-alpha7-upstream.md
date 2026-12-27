# Alpha 7 — upstream integration candidate

This merge retains the tablet-tested Alpha 6 commit `412a984207100917e1cac57c872268bd8ffd5de0`
(`release/alpha6-signed`, signed APK versionCode 2079) and incorporates upstream RustDesk
master commit `8cf22665d2fa4023bfb2f04767f30cfae449d244` (99 upstream commits since the common ancestor).

## Reconciliation

- Preserve all controller-only Android removals, application ID, manifest restrictions,
  incoming rendezvous guard, signed-update workflow and all touchpad/diagnostics code.
- Resolve reconnect behavior in `model.dart`: upstream MCP-window status plus our
  Android synchronous reconnect and pressed-button reset.
- Resolve the Rust FFI insertion: retain both new APIs, using the upstream guarded
  pointer entry point for our synchronous wrapper so desktop input ownership is respected.
- Merge Russian translations from both branches.
- Keep upstream hold-drag cancellation and keyboard permission checks, using the
  effective screen mode rather than the saved legacy preference.
- Integrate upstream partial wheel-notch accumulation into our modifier-bearing wheel
  messages; discard old fractional input when the active modifiers change.
- Preserve the upstream Android scroll-factor handler. The upstream MCP server is
  desktop-only (`src/lib.rs` and native FFI platform guards); it is not started on Android.

## Validation

The experimental branch `experiment/upstream-sync-alpha6` can compile, run regression
tests and check the intermediate APK for host-only permissions. Its signing job is
explicitly skipped; the permanent signing environment remains restricted to
`experiment/controller-only-signed`. Never install the intermediate artifact.

The installed Alpha 6 is unchanged. After successful validation, integrate into the signed
branch with the same signing key and a higher Android versionCode.

Repeat the Alpha 6 device tests, especially the first touchpad pinch after connecting
(one initial failed attempt was observed; subsequent attempts worked), both zoom modes,
Ctrl across separate scroll gestures, native drag, touchscreen, and mode switching.
Add upstream wheel and modifier regression tests to the build.
