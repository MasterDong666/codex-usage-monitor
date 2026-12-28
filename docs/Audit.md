# Release review · v1.0.0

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
