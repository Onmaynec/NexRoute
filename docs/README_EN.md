# NexRoute 🧭

[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](../LICENSE)
[![Windows](https://img.shields.io/badge/Windows-10%20%7C%2011-0078D6?logo=windows)](COMPATIBILITY.md)
[![Flowseal baseline](https://img.shields.io/badge/Flowseal-1.10.3-6f42c1)](UPSTREAM.md)
[![Version](https://img.shields.io/badge/version-0.9.3-24e1d6)](../.service/version.txt)

NexRoute is a local Windows route-control toolkit for DPI desynchronization strategies. It manages `winws` and WinDivert, service-specific filter scopes, release verification, and rollback on Windows 10 and Windows 11 x64.

> NexRoute is not a VPN, proxy, or anonymity service. It does not change the public IP address.

## Version 0.9.3 — Update Integrity & Recovery

The updater verifies the extracted file set, sizes and SHA-256 values before applying a package. A journal written before runtime shutdown distinguishes interrupted preparation from an interrupted copy. Recovery checks the backup before stopping processes. These checks apply once the new updater is installed. [Release notes](../.github/release-notes/v0.9.3.md).

## Version 0.9.2 — DNS Recovery & Task Isolation

DNS-over-TLS changes verify the resolver process and both loopback listeners. The logon task changes only after direct and system probes succeed. An unsuccessful switch attempts resolver and adapter recovery independently. For `rollback-failed`, inspect `recovery` in `.service/dot/transaction.json` and compare each adapter with its backup before retrying. [Release notes](../.github/release-notes/v0.9.2.md).

## Version 0.9.1 — Performance & Stability

Faster bounded JSONL writes; one validated asynchronous status reader for Tray and Dashboard; primary RU/EN labels; Strategy Lab refuses active/unverified worker runtimes and verifies legacy service restoration. [Acceptance](RELEASE_0.9.1_ACCEPTANCE.md).

## Version 0.9.0 — Quality & Observability

Five repeated HTTPS rounds with a fixed target schedule and rotated order, descriptive uncertainty, stale-context warnings, bounded local history, a ZIP file inventory and recurring npm audit. Pages refreshes after a successful release. [Acceptance](RELEASE_0.9.0_ACCEPTANCE.md).

## Version 0.8.0 — Runtime Architecture

Bounded worker failover, retry after launch failure, revision-checked probes outside the global lock, isolated corrupt state, current-context strategy recommendations and installation-owned scheduled tasks. See [acceptance](RELEASE_0.8.0_ACCEPTANCE.md).

## Version 0.7.4 — Critical Safety Hotfix

Mandatory four-subject attestation verification precedes package extraction; backups are installation-scoped and hash-checked, interrupted copies leave a recovery journal, and automatic discovery checks its cooldown before requesting metadata. DNS resolver termination requires process identity and DNS snapshots distinguish families and configuration modes.

When migrating from 0.7.3 or older, stop the old runtime, manually verify all four release assets and extract into a separate directory. Do not copy stale PID records. Real Windows network and interruption tests remain explicit acceptance gates.

## Version 0.7.3 — Runtime safety and stability

Scoped runtime control, explicit rollback/launch failure states and isolated corrupt worker records. Before updating from 0.7.2, stop its old runtime and other winws installations; the old updater does not yet have the new safeguards. See [runtime safety](RUNTIME_SAFETY_073.md).

## Version 0.7.2 — Service Matrix and worker management

Worker process ownership now verifies PID, process start time and executable path before termination. The supervisor is installation-scoped, failover uses cooldown and only measured alternatives, and shared domain/IP capture scopes are reported rather than silently ignored.

The classic Diagnostic Core includes local worker status, per-service restart/stop/start and scope overlap counts. Privacy-minimised exports include only aggregate worker counts, without PIDs, network identifiers or user paths.

See [Worker runtime 0.7.2](WORKER_RUNTIME_072.md) for operational details.

## Previous: Strategy Lab and diagnostics

Strategy ranking is now based on repeated HTTPS measurements; DNS/TLS/ICMP/HLS/stream and DPI-range probes provide separate evidence. TLS validates server certificates and hostname. A privacy-minimised diagnostic report excludes raw logs, user paths, DNS addresses and network identities.

See [Strategy Lab and Diagnostics](STRATEGY_LAB_DIAGNOSTICS.md) for the measurement and privacy contract.

## Previous: Strategy Manifest

The 21 specialized NexRoute profiles now come from a versioned JSON manifest, not a hard-coded PowerShell catalog. The parser rejects unknown fields, unsafe paths and unsupported modes. Golden fixtures compare every generated BAT with the original 0.6.3 implementation. Manifest and per-profile SHA-256 digests are included in package and release provenance.

See [Strategy Manifest](STRATEGY_MANIFEST.md) for the schema and compatibility contract.

## Previous production hardening

Version 0.7.2 aligns docs, website, build examples and release metadata with Flowseal 1.10.3. Regression tests cover documentation and the 0.6.5 → 0.7.2 updater migration.

Existing runtime and release-verification capabilities are retained:

- isolated per-service workers with unique process state, logs, strategies, and non-overlapping filter scopes;
- deterministic failover thresholds, recovery, cooldown, maximum-switch limits, and synthetic fault injection;
- streamed throughput measurement, HLS manifest/segment readiness, and separate TCP/TLS and UDP transport results;
- pinned transactional DNS-over-TLS and platform-gated Windows DoH;
- stable adapter identities and restart-safe network-profile reconciliation;
- IPv4-only, IPv6-only, and dual-stack synthetic worker coverage;
- native tray, notifier, Strategy Lab Dashboard, and Validation Viewer executables;
- Windows `ToastGeneric` delivery with explicit `ToastNotifier.Setting` checks and native balloon/legacy fallback;
- reversible evidence-based repair transactions and a validated Strategy Builder;
- portable GitHub artifact-attestation verification without a preinstalled GitHub CLI;
- detached update transactions and migration fixtures from 0.4.1 and 0.5.0.

See [RELEASE_0.9.3_ACCEPTANCE.md](RELEASE_0.9.3_ACCEPTANCE.md).

## Release assets and verification

A complete 0.9.3 release contains four related assets:

```text
NexRoute-0.9.3-win-x64.zip
NexRoute-0.9.3-win-x64.zip.sha256
NexRoute-0.9.3-validation.json
NexRoute-0.9.3-validation.md
```

All four subjects are covered by one GitHub artifact attestation. The portable verifier checks immutable release URLs, the package checksum, and every attested subject before installing the validation report and matching local verification receipt.

Manual verification:

```powershell
gh attestation verify .\NexRoute-0.9.3-win-x64.zip --repo Onmaynec/NexRoute
gh attestation verify .\NexRoute-0.9.3-win-x64.zip.sha256 --repo Onmaynec/NexRoute
gh attestation verify .\NexRoute-0.9.3-validation.json --repo Onmaynec/NexRoute
gh attestation verify .\NexRoute-0.9.3-validation.md --repo Onmaynec/NexRoute
```

The Validation Viewer does not automatically trust imported JSON. A document remains `attestation-not-verified` until a digest-matched local receipt exists. Wrong product/version documents, duplicate check IDs, unknown statuses, and inconsistent overall status are rejected.

## Product capabilities

- 22 upstream Flowseal strategies (21 specialized NexRoute refresh profiles);
- 15 Service Matrix profiles;
- per-service worker isolation and deterministic failover;
- Strategy Lab history, scoring, recommendations, and native Dashboard;
- privacy-safe Diagnostics;
- stable updater with checksum, attestation, backup, health checks, and rollback;
- native tray and notification delivery fallback;
- signed machine-readable and human-readable validation reports;
- locked Flowseal upstream and tracked patch report.

## Quick start

1. Download the ZIP, checksum, and both validation reports from the same GitHub Release.
2. Verify them with the bundled portable verifier or `gh attestation verify`.
3. Fully extract the archive into a new directory.
4. Run `NexRoute.lnk`, `nexroute.bat`, or `service.bat` as administrator.
5. Select a strategy and configure `[14] SERVICE MATRIX`.
6. Use `[12] STRATEGY LAB` to compare strategies.
7. Use the tray to open the Dashboard and Validation Viewer.
8. Use `[6] CHECK UPDATES` or `nexroute-update.cmd` for updates and rollback.

Do not run BAT or CMD launchers directly from the ZIP archive.

## Honest limitations

Automated CI proves source contracts, online/offline package construction, native binary self-tests, synthetic workers, updater rollback, package identities, and signed validation reports. It does not claim to prove ISP-specific bypass behavior, a visible toast in a signed-in desktop session, physical adapter transitions, live DoH routing, or full live IPv6 bypass. Those capabilities remain `experimental` or `unsupported` until real-machine evidence exists.

Build provenance verifies the release workflow, repository, source commit, and asset digests. It does not replace Windows Authenticode code signing.

## Licensing

Original NexRoute code, website, documentation, and branding use the MIT License. Flowseal, zapret, and WinDivert remain subject to their own licenses and notices.
