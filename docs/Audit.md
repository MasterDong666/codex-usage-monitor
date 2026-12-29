# Release review · v1.1.0

This update adds an opt-in, self-hosted Worker and a Mac pairing panel. The v1.0.0 review below remains applicable to local account and quota handling.

| Boundary | Checks |
| --- | --- |
| Mac pairing | Strict ASCII workers.dev origin, 256-bit pairing secret, HTTPS bearer header, no redirects, cookies, disk cache or request payload. Login Keychain add, read, update and deletion verified in a separate namespace. |
| Public feeds | Three live public mirrors checked from a Mac. Worker fetch verified separately. Fixed hosts, author and post filtering, no redirects, response caps and no XML external entities. |
| Worker | Standalone ES modules with no third-party runtime packages. A five-minute Cron Trigger and SQLite Durable Object run under Workers Free. Secrets are separate from the source and state. The Mac sends no quota, identity or history. |
| Endpoint behavior | Live anonymous and invalid-token requests rejected. Wrong method, query parameters and payloads rejected. Status allowlist, fixed test payload, rate limits, retries, expiry, cross-source reordering and deduplication reviewed. |
| Notification | A live test received a successful response from Bark. Gateway acceptance does not establish delivery to any particular device. No actual quota reset is simulated. |
| Release | 43 Swift tests, 19 Node tests, synthetic native checks, archive and signature validation. New images contain only isolated demo data. Wrangler is a separate deployment tool. |

**Limits.** Free mirrors, gateway and notification routing have no end-to-end delivery guarantee. Providers see network metadata. Public alerts pass through Bark in plaintext inside HTTPS, without end-to-end encryption. Workers access depends on regional network reachability. Lost acknowledgements can lead to duplicate notifications. See [security](../SECURITY.md) and [delivery semantics](Architecture.md).

## Release review · v1.0.0

This is a maintainer review of the community distribution. It is not an independent security certification.

| Boundary | Checks |
| --- | --- |
| Source | New Git repository populated from an explicit file list. No prior Git history, build caches, captured logs or personal profiles imported. |
| Credentials | Checked signed executable selection, browser destination validation, per-profile homes, Keychain configuration, environment filtering, stdio handling and identity mismatch behavior. |
| Local state | Checked private file modes, rejection of linked settings files, SQLite path handling and parameter binding. Fresh installation has no profiles and no public polling. |
| Network | Reviewed public endpoints, response limits, redirect policy, XML parsing, original-post link construction and separation from Codex account reads. |
| Screenshots | Generated in an isolated test harness, marked as demonstrations and visually reviewed. |
| Release | Apple Silicon build, ad-hoc signature verification, archive extraction, executable permissions, four-file bundle allowlist, path checks and SHA-256 manifest. |
| Tests | Offline Swift tests, native layout checks, a clean-home startup, and separate opt-in live provider checks. |

The scanner used for this review was [Gitleaks](https://github.com/gitleaks/gitleaks) with redaction. Secret pattern matching was supplemented with binary string checks, review of data flows and manual inspection of publication assets. A passing scan alone cannot exclude every possible secret.

## Dependencies and licensing

The package has no external Swift dependencies. It links Apple platform frameworks and system SQLite. The app icon is drawn by the included Swift script. System symbols are requested by name at runtime. No third-party client, fonts, provider archives or standalone system symbol artwork are redistributed. The official Codex executable is a separate user installation. Gitleaks and GitHub CLI are development tools and are absent from the bundle.

The MIT license covers project code and original assets. It grants no rights to service names, trademarks, external services or public posts. Users remain responsible for following the terms of the services they access. The app is independent of OpenAI.

## Remaining risks

The signed CLI, its configuration and the local macOS account are part of the trust boundary. Local records are plaintext protected by filesystem permissions. Public providers see network metadata and can delay, mislabel or omit posts. The classifier is heuristic. Neither a feed report nor an elapsed countdown can prove a balance change. Native notification delivery depends on local permission and Focus settings. The app has no Developer ID notarization.
