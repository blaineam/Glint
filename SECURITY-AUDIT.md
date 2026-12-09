# Security Audit

- **Last audit:** 2026-12-09 (AI-assisted, Claude, iterative loop)
- **Audited commit:** f4daa37d33fd718f31927eeb4ac07faffc674157
- **Result:** clean with accepted risks
- **Method:** see AUDIT-PROMPT.md template (checklist + fix-until-clean loop)

## Findings fixed
| # | Severity | Area | Summary | Fix commit |
|---|----------|------|---------|------------|
| 1 | Low | Data exposure / authz | Linux control socket was created with the default umask and, when `XDG_RUNTIME_DIR` is unset, lives in /tmp: another local user could have sent brightness/volume/quit commands. Now chmod 0600 right after bind (bind fails closed if chmod fails). | f4daa37 |
| 2 | Low | DoS | Control socket read an unbounded line per connection; now capped at 4096 bytes. | f4daa37 |
| 3 | Low | Supply chain / CI | 10 third-party and first-party actions were pinned to floating tags; now pinned to commit SHAs (Dependabot keeps them current). | f4daa37 |
| 4 | Low | CI | `store-screens.yml` interpolated a dispatch input into a PowerShell script; now passed via env. `pages.yml` granted `id-token: write` to the build job; now only to deploy. Checkouts that never push no longer persist credentials. | f4daa37 |
| 5 | Info | Supply chain | serde/serde_core/serde_derive 1.0.229 were yanked; bumped to 1.0.230 (linux and windows lockfiles). | f4daa37 |

## Accepted risks (do not re-raise)
- The udev rule grants the seat user read access to keyboard event devices (`uaccess`); that is how global brightness/volume keys work, and it is documented in the rule and README.
- `install.sh` runs `sudo` on the freshly installed per-user binary for one-time setup; anything already running as that user could swap it, but could equally run its own code as that user.
- `release.yml` and `cut-release.yml` keep workflow-level `contents: write` and persisted checkout credentials because they publish releases and push the version stamp.
- cargo audit unmaintained notices (zbus_names, zvariant, zvariant_derive, pin-project-lite) are not vulnerabilities.
- No network listener, HTTP client, or secret handling exists in the app; the only IPC is the per-user Unix socket.

## Owner action required
- None. Not verified locally: the Linux-only socket change (macOS host cannot compile linux/src/app.rs); CI will build it.

## History
| Date | Commit | Passes | Result |
|------|--------|--------|--------|
| 2026-12-09 | f4daa37d33fd718f31927eeb4ac07faffc674157 | 2 | clean with accepted risks |
