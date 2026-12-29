<p align="center"><img src="docs/images/icon.png" width="96" alt="Codex Radar icon"></p>
<h1 align="center">Codex Radar</h1>
<p align="center">Compare Codex limits across accounts, right from the macOS menu bar.</p>
<p align="center"><a href="README.zh-CN.md">简体中文</a> · <a href="https://github.com/MasterDong666/codex-usage-monitor/releases/latest">Download for Apple Silicon</a> · <a href="SECURITY.md">Security</a> · <a href="CHANGELOG.md">Changelog</a></p>

**macOS 14+ · Apple Silicon · Swift 6 · MIT**<br>
An independent community project, unaffiliated with OpenAI. The current app interface is in Simplified Chinese.

Which account has enough capacity for the next coding session? A single percentage can hide a binding weekly limit or a model-specific pool. Codex Radar puts two accounts side by side and keeps each reported window visible. It never spends a reset credit or sends a prompt to measure capacity.

<p align="center">
  <img src="docs/images/overview.png" width="310" alt="Demo of a reset forecast, two accounts and separate quota windows">
  <img src="docs/images/history.png" width="410" alt="Demo of observed usage history in dark mode">
</p>

*Both views were rendered with synthetic data. The announcement, plans, names and percentages are illustrative.*

## What you can do

- **Pin two accounts.** Add more in the panel. Keep the automatic display or choose a specific window. The menu bar adapts to camera cutouts and changes in available space.
- **Read the limiting window.** Automatic mode shows the lowest valid remaining percentage in the main pool. Missing windows stay absent. At a reset deadline, the reading waits for confirmation.
- **Follow trends.** Review up to 90 days of local samples. Charts separate reset cycles. Optional daily token totals stay separate from quota percentages.
- **Get notified.** Enable alerts for remaining capacity below 20%, 10% and 5%, or observed recovery. Enable launch at login in Settings.
- **Watch public reset news.** Optionally follow public posts and replies from [@thsottiaux](https://x.com/thsottiaux). On-device English rules distinguish forecasts, completion reports and policy changes. A completion report triggers fresh reads for the first two accounts. It cannot prove an individual reset.
- **Get alerts while your Mac is off.** [Set up phone alerts](docs/Cloud.md) to receive public announcements through Bark on iPhone or a paired Apple Watch.

## Install

1. Install a compatible, OpenAI-signed Codex executable, such as the one bundled in the ChatGPT or Codex Mac app. Subscription data requires a supported ChatGPT login. API-key-only sessions and ChatGPT web message counts are outside the scope of this tool.
2. Get **Codex-Radar-1.1.0-arm64.zip** and **SHA256SUMS.txt** from [Releases](https://github.com/MasterDong666/codex-usage-monitor/releases/latest). In their download folder run `shasum -a 256 -c SHA256SUMS.txt`. Stop if verification fails.
3. Unzip, move **Codex Radar.app** to Applications and open it. Look for a gauge in the menu bar. There is no Dock icon. If the menu is crowded, reopen the app from Spotlight.

The binary is ad-hoc signed and has no Apple Developer ID notarization. macOS may block downloaded copies. If this happens, review the source and build locally. Keep Gatekeeper enabled.

## First run

| Control | Action |
| --- | --- |
| 添加账号 → ＋ 添加账号 | Add an alias. Choose independent ChatGPT sign-in in the browser, or explicitly reuse the existing local Codex session. |
| 显示在菜单栏 | Pin up to two accounts. Use the disclosure arrow to pick a quota window. |
| 使用历史 | Inspect the selected account and time range, or clear its sampling history. |
| 设置 | Change refresh frequency, enable notifications and test delivery, or configure launch at login. |
| Tibo · X → 自动检查 | Opt into public feeds. The initial interval is five minutes, adjustable from 1 to 1,440 minutes. 立即检查 performs a manual check. X alerts have their own switch. |
| 设置 → 手机推送 → 配置与状态… | Pair your own Worker, check the last successful poll and send a test notification. |

Account deadlines use the Mac’s time zone. Announcement times use Beijing time. Unknown timing stays unknown. Public mirrors can miss posts or go offline, and the classifier can miss implied or image-only announcements. A failed poll preserves the last successful timestamp.

## Phone alerts while your Mac sleeps

The optional [cloud setup](docs/Cloud.md) runs in your own [Cloudflare Workers Free account](https://developers.cloudflare.com/durable-objects/platform/pricing/). By default, a Worker checks Tibo’s public posts and replies every five minutes. A SQLite-backed Durable Object tracks delivery and filters duplicates. [Bark](https://github.com/Finb/Bark) delivers announcements with Beijing times and a link to the original post. No paid X or AI API is required.

1. Allow Bark notifications on your iPhone. For [Apple Watch mirroring](https://support.apple.com/en-us/108369), enable Bark under **Watch → Notifications**. Apple normally shows the alert on one device at a time.
2. Deploy the Worker with the Bark device key in a Cloudflare secret. Pair the Mac using the Worker URL and a separate pairing key, saved in macOS Keychain. Send a test and confirm receipt on your device.
3. To stop cloud checks, remove the Cron Trigger in Cloudflare. Mac notification settings and unpairing affect only this Mac.

Free feeds and push delivery have no service guarantee. Alerts can be late or missed. The Worker never receives ChatGPT credentials, account quotas or usage history. Personal recovery checks still require the Mac app.

## Under the hood

The [SwiftUI and AppKit shell](Sources/Monitor) drives a [Swift core](Sources/UsageCore) over the signed CLI’s local [app-server protocol](https://developers.openai.com/codex/app-server/). A quota read checks identity before and after the request. Independent profiles use separate Codex home directories and the macOS Keychain. Opting into the default session retains Codex’s existing credential policy.

There is no developer-operated backend, analytics SDK or paid API requirement. Account queries use Codex’s normal network connection. Optional public feeds use a separate credential-free HTTPS client. See [data boundaries](SECURITY.md) and [design notes](docs/Architecture.md).

## Build and verify

Use an Apple Silicon Mac with Xcode Command Line Tools and Swift 6. No external Swift packages are required.

~~~sh
git clone https://github.com/MasterDong666/codex-usage-monitor.git
cd codex-usage-monitor
Scripts/swift.sh test
Scripts/native-checks.sh
Scripts/package.sh
Scripts/release-check.sh
open "dist/Codex Radar.app"
~~~

The native checks render synthetic fixtures in a temporary store. An optional network check, `Scripts/live-feed.sh`, contacts only the public mirrors. [Examples](Examples) show a settings template and a sample quota response. The app never imports these automatically.

[Contributing](CONTRIBUTING.md) · [Release audit](docs/Audit.md) · [MIT license](LICENSE)
