# Self-hosted and shared core task list

[English](ROADMAP.md) | [简体中文](zh-CN/ROADMAP.md)

**Continue with P0.2.** Build the server from this checkout. The [v0.4.0-dev.1 pre-release](https://github.com/philpm/HolePunch/releases/tag/v0.4.0-dev.1) supplies compatible client binaries, but its server predates the installation commands. The proposed next pre-release is `v0.4.0-dev.2`. Keep both language versions of this checklist in sync and mark tasks complete after verifying their acceptance criteria.

## Baseline

- [x] Publish native server and CLI archives with checksums for Linux x64/ARM64, macOS Intel/Apple Silicon and Windows x64. Signed desktop installers and registry images remain pending.
- [x] Implement single-admin management, TCP/UDP/Web tunnels, domains, per-tunnel rate limits, local sites, backup/restore, bilingual setup, and native, source and Compose deployment.
- [x] Implement console commands and script endpoints for foreground enrollment. The [shell](../web/install-client.sh) and [PowerShell](../web/install-client.ps1) installers verify the archive and install only the CLI and patched rathole. Offline installation and reuse are supported. See the [CLI guide](CLI.md).

## P0 · Finish client enrollment and prepare the next pre-release

- [x] **P0.1 · Test a clean device.** Follow [Development](DEVELOPMENT.md) and [Testing](TESTING.md). Create a client in the rebuilt console, copy the command, enter the code separately and reach a local service through the tunnel. Verify code expiry, reuse rejection and reconnect with the saved binding. Check both languages, keyboard access, mobile layout, light/dark themes and draft preservation. Never include a code or token in the command or test evidence.
- [ ] **P0.2 · Validate all five targets.** Run the [installer tests](../tests/test_client_installer.py) and the [packaged smoke test](../tests/smoke-native.py) with fresh archives. Exercise online and offline installation, invalid checksums, repeat runs and paths with spaces. Check Windows profile persistence without `HOME` and interactive terminal input on POSIX.
- [ ] **P0.3 · Review and integrate.** Review open [dependency updates](https://github.com/philpm/HolePunch/pulls) separately. Check the public diff and history for sensitive data, verify private vulnerability reporting, review translations and require passing CI and review before merging. Give Cloud the exact public core revision to pin after review.
- [ ] **P0.4 · Coordinate releases.** Follow [Release](RELEASE.md) from a clean checkout. Align Cargo versions, lockfiles, changelogs, bilingual quickstarts and the tag. Test local archives before publication. Both editions download Self-hosted assets by core version. Publish those archives and adjacent checksums first, verify the public commands from a clean device, then complete Cloud release validation.

## P1 · Trial readiness

- [ ] Exercise Linux systemd and Compose, native Windows and both Mac architectures. Rehearse upgrade, restore from an off-host backup and rollback. Confirm existing device bindings and tunnel endpoints survive.
- [ ] Verify public DNS, certificate issuance, TCP/UDP/HTTPS traffic and recovery after an outage. Run a 24-hour mixed workload and record resource peaks, errors and reconnection times.
- [ ] Publish versioned container images after validation and test a fresh deployment using release Compose. Verify administrator login and a working tunnel.
- [ ] Coordinate a small trial with [HolePunch Cloud](https://github.com/philpm/HolePunch-Cloud). Cloud owns SMTP, accounts, tenant isolation and quotas. Keep operational data and raw evidence outside Git.

## P2 · Client experience

- [ ] Add one-time enrollment to the [desktop client](../apps/desktop/README.md) using the shared client core. Verify credential storage, tray behavior and logout.
- [ ] Offer opt-in background operation and autostart during installation. Test restart and removal without losing the device binding.
- [ ] Add redacted diagnostic export and native upgrades with rollback. Sign desktop packages and notarize macOS builds before distribution.

## P3 · Routing

- [ ] Specify remote node identity, protocol and health checks. Measure real links before implementing region selection, placement and failover. Keep cumulative traffic accounting and caps outside the [product scope](EDITIONS.md).
