# Security and privacy

## Report a vulnerability

Use [GitHub private reporting](https://github.com/MasterDong666/codex-usage-monitor/security/advisories/new) for sensitive issues. If unavailable, ask the maintainer to enable it without posting details. Include the version, expected behavior, observed behavior and a minimal reproduction using invented inputs. Never submit credentials, login URLs, full diagnostics, usage databases or screenshots of real accounts.

## Data boundaries

| Function | What leaves the Mac | What stays on disk |
| --- | --- | --- |
| Quota and activity | The official Codex process makes its normal authenticated requests. Browser sign-in goes to OpenAI. | Alias, salted identity binding, recent snapshot and optional history |
| Independent account | Codex handles browser authorization with its own home and Keychain policy. | Its Codex directory, separate from other profiles |
| Existing local session | Only after explicit selection, the app asks the installed CLI to use its existing login. | Codex retains its own credential configuration, which may use file storage |
| Public announcements | A fixed HTTPS timeline request to tibosay.com, api.fxtwitter.com or ruf.st. Hosts see ordinary network metadata. | Public post text, deduplication IDs, timestamps and verification outcomes |
| Opening a post | The default browser visits x.com and may use its own cookies. | Browser history follows the browser’s policy |

No telemetry service, remote classifier or credential import. The feed reader disables credential storage, cookies and automatic redirects. Responses are size-limited. XML external resolution is disabled. Notification targets are rebuilt from numeric post IDs. Public text is untrusted and never executed.

Data lives in the current user's **Library → Application Support → Codex Radar Community** folder. Directories use owner-only access and app records use mode 0600. Records are not separately encrypted. Local administrators, processes running as you, backups and lock-screen previews can expose private information. Use a private alias and configure notification previews accordingly.

## Control and removal

- An empty installation makes no quota requests. Automatic public checks and X alerts are off. A manual public check still contacts mirrors.
- Disable recording to stop new samples. Clear existing sampling history per account. The most recent reading remains available. History is pruned on writes after 90 days.
- Remove independent profiles inside the app while online to sign out through Codex. Removing a local-session profile leaves the original session intact.
- Before uninstalling, turn off launch at login, remove independent accounts, quit, and remove only the community support folder if you want to erase all local state.
- Never share your Codex home, support directory or login URL. If you suspect credential exposure, revoke affected sessions through the provider and review account activity.

The current release is ad-hoc signed. The published SHA-256 manifest checks download integrity, but a checksum hosted with a binary does not establish publisher identity. Inspect the tagged source and build locally if needed.

## Optional self-hosted alerts

- The Mac sends only a separate bearer token to the exact workers.dev origin paired by the user. The origin and token are stored together as a non-synchronizing login Keychain item. Pair only with your own deployment. A re-signed build can trigger a Keychain approval prompt.
- Workers Secrets hold RADAR_TOKEN and BARK_KEY. The Worker handles public announcements, provider metadata, temporary delivery signals, deduplication IDs and health counters. The app has no endpoint for uploading account details, personal quotas, activity, cookies or device keys. No service is operated by the project maintainer.
- The Worker posts a device key and notification content to the fixed Bark gateway over HTTPS. Cloudflare and Bark are trusted processors. Payloads are not end-to-end encrypted. APNs and lock-screen previews may show alerts. HTTPS endpoints can see ordinary network metadata. Free sources are unofficial and cannot authenticate the author's statements.
- Production code does not log request bodies, tokens or upstream errors. Avoid logging request headers in your own tooling. Keep deployment credentials in the OS keychain and use encrypted [Worker Secrets](https://developers.cloudflare.com/workers/configuration/secrets/). Never put them in Git, plaintext configuration or command arguments.
- A leaked pairing token allows status reads, fixed test requests and throttled checks. Replace it in Cloudflare and re-pair the Mac. Revoke exposed Bark keys at the device and update the Worker. Unpairing does not pause Cron. See the [deployment guide](docs/Cloud.md) for cleanup.
