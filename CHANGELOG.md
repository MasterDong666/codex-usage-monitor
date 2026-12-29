# Changelog

## 1.1.0 — 2026-12-29

- Add [optional phone alerts](docs/Cloud.md) for public reset announcements while the Mac is asleep or off. A self-hosted Cloudflare Worker checks Tibo’s posts and replies every five minutes by default. A SQLite-backed Durable Object tracks delivery and deduplicates messages.
- Apply the desktop classification rules to cloud announcements. Send Beijing times and original links through Bark on iPhone, with optional Apple Watch mirroring.
- Add **设置 → 手机推送** for Keychain-backed pairing, monitoring status and test notifications. ChatGPT credentials, account quotas and usage history stay out of the cloud monitor.

## 1.0.0 — First public release

- Compare two pinned accounts and inspect additional accounts from a native menu bar panel.
- Display provider-reported windows, local reset countdowns, low-balance alerts and recovery observations.
- Store per-account history and draw charts without joining unrelated reset cycles.
- Optionally monitor public reset announcements with local classification and source failover.
- Start with no accounts, an independent application identifier and storage folder, and opt-in public polling.
- Include a synthetic UI harness, offline protocol tests and a verified Apple Silicon ZIP build.

The public edition has its own version sequence. It does not migrate data from other builds.
