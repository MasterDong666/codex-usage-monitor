# Contributing

A small pull request with a regression test is the easiest change to review. Describe the user-visible behavior, the invariant being protected and the checks you ran. Please keep the runtime free of third-party dependencies unless a concrete need justifies one.

- Run **Scripts/swift.sh test** for protocol, persistence, classification and notification logic.
- Run **Scripts/native-checks.sh** in a graphical Mac session for synthetic profiles, menu geometry and anonymous screenshots.
- Run **Scripts/live-feed.sh** only when you intend to contact public providers. A temporary outage should not break offline unit tests.
- Run **Scripts/package.sh** and **Scripts/release-check.sh** before a release. Verify the extracted app in a clean environment.

The [preference template](Examples/preferences.example.json) documents safe initial choices. Configure them in the UI. Do not replace a live settings file with this example. The application generates a unique salt and profile IDs locally. The [sample response](Examples/quota.demo.json) exercises one weekly window with no reset date.

Use synthetic inputs only. Inspect staged files, commit author metadata, screenshots and archive contents. Run a redacted secret scan before pushing. Never attach real account exports or diagnostic bundles. See [SECURITY.md](SECURITY.md) for private reporting.
