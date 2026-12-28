# Design notes

The app answers two separate questions. Which window is limiting an account now? Has a public announcement given a reason to check again?

~~~mermaid
flowchart LR
    CLI[Signed local Codex] -->|JSON over stdio| Q[Identity and quota validation]
    Q --> S[Per-profile snapshot and SQLite history]
    S --> UI[Menu bar and charts]
    F[Public HTTPS feeds] --> R[Author filter and local rules]
    R --> A[Deduplicated archive]
    A --> UI
    A -->|Completion report| V[Request a new quota read]
    V --> CLI
~~~

## Account reads

[CodexClient](../Sources/UsageCore/CodexClient.swift) verifies the executable's signing requirement before launch. Each process receives an allowlisted environment, a selected home and a fixed working directory. Requests and responses use local pipes. Cancellation, timeouts and bounded frames keep a broken peer from blocking the UI indefinitely.

A reading checks the user identity before and after fetching limits, and validates the workspace against the locally bound profile when available. A changed identity hides the previous snapshot. A failed connection can leave a timestamped historical reading in the panel. A missing field cannot turn into a valid zero or full quota.

[MonitorModel](../Sources/Monitor/MonitorModel.swift) limits parallel account reads to two. The next scheduled read considers the selected interval and actual window deadlines. A passed deadline invalidates the old value even in manual mode.

## History

[History](../Sources/UsageCore/History.swift) keeps a separate SQLite database for each profile. Samples belong to a quota pool and duration. The displayed decline sums only decreases between samples with the same unexpired reset deadline. Gaps, replenishments and changing windows limit what can be inferred. The graph downsamples by retaining local extrema.

## Public reports

[RadarFeed](../Sources/UsageCore/RadarFeed.swift) reads public timelines and filters parents, reposts and provider annotations. [RadarRules](../Sources/UsageCore/RadarRules.swift) can return both a completion report and an upcoming event for one post. Relative times are anchored to publication. Ambiguous wall times have no countdown.

[RadarArchive](../Sources/UsageCore/RadarArchive.swift) rotates providers and rejects a timeline older than the latest known post. It stores up to 200 posts and 2,048 IDs. Persistence precedes notification. A crash between those operations can suppress a notification. Old initial imports are quiet except for fresh announcements and still-actionable forecasts.

Only a newly read account snapshot can establish an observed increase. A full balance, missing baseline or delayed rollout may prevent confirmation. Public providers may omit replies or stop working. The UI keeps the last successful check separate from the latest attempt.
