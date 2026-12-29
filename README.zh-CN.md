<p align="center"><img src="docs/images/icon.png" width="96" alt="Codex Radar 图标"></p>
<h1 align="center">Codex Radar</h1>
<p align="center">在 Mac 菜单栏比较两个账号的 Codex 剩余额度，查看重置时间和本机使用趋势。</p>
<p align="center"><a href="README.md">English</a> · <a href="https://github.com/MasterDong666/codex-usage-monitor/releases/latest">下载正式版</a> · <a href="SECURITY.md">安全说明</a> · <a href="CHANGELOG.md">更新日志</a></p>

**macOS 14 及以上 · Apple Silicon · Swift 6 · MIT**<br>
独立社区项目，与 OpenAI 无隶属关系，未经 OpenAI 官方背书。当前界面为简体中文。

一次长任务开始前，我想知道哪个账号还有足够的额度。单个百分比容易掩盖周额度或模型限制，所以面板保留了服务端实际返回的每个周期。查询无需发送模型请求，也不会消耗重置权益。

<p align="center">
  <img src="docs/images/overview.png" width="310" alt="双账号、独立周期与重置预告演示">
  <img src="docs/images/history.png" width="410" alt="深色模式下的历史曲线演示">
</p>

*截图由隔离测试生成。昵称、套餐、读数和重置预告均为虚构示例。*

## 核心功能

- **多账号比较**　可管理多个账号，固定两个到菜单栏。根据刘海区域和菜单空间切换紧凑布局。按住 ⌘ 拖动可换位置。
- **按真实周期显示**　默认取主额度池中剩余最低的有效窗口，也能指定周期。只返回周额度的账号不会多出 5 小时倒计时。到达重置时间后等待官方读数确认。
- **本机使用历史**　保留最多 90 天采样，跨重置周期断开曲线。每日 Token 统计单列，不用于推算百分比。
- **系统通知**　剩余低于 20%、10%、5% 或实测恢复时提醒。支持手动刷新、自动刷新和登录 Mac 时启动。
- **可选的 X 监测**　跟踪 [@thsottiaux](https://x.com/thsottiaux) 的公开帖子和回复。本机英文规则区分重置预告、完成公告及额度调整。明确的完成公告触发面板前两个账号重新查询，实际恢复情况以官方读数为准。
- **关机后也能接收公告**　可选配[手机推送](docs/Cloud.md)，通过 Bark 在 iPhone 或配对的 Apple Watch 上接收重置提醒。

## 安装

1. 使用 Apple Silicon Mac，保留由 OpenAI 签名的兼容 Codex 程序，例如官方 ChatGPT 或 Codex Mac 客户端内置的版本。订阅额度需要受支持的 ChatGPT 登录。仅有 API Key 无法读取，工具也无法获取 ChatGPT 网页消息次数。
2. 从 [Releases](https://github.com/MasterDong666/codex-usage-monitor/releases/latest) 下载 **Codex-Radar-1.1.0-arm64.zip** 和 **SHA256SUMS.txt**。在下载目录执行 `shasum -a 256 -c SHA256SUMS.txt`，校验失败请停止安装。
3. 解压，将 **Codex Radar.app** 拖入“应用程序”并打开。菜单栏会出现仪表图标，Dock 中没有图标。若菜单栏过于拥挤，可从 Spotlight 再次打开应用。

发布包采用本机临时签名，未经过 Apple Developer ID 公证。若 macOS 阻止运行，可审阅源码后在本机构建，无需关闭系统安全防护。

## 首次使用

首次启动没有预设账号。点击菜单栏图标，选择 **添加账号 → ＋ 添加账号**，输入昵称。可通过浏览器授权独立登录，也可主动选择本机 Codex 已有登录。无需粘贴令牌。

| 入口 | 操作 |
| --- | --- |
| 账号 | 打开“显示在菜单栏”固定账号，展开卡片可选择周期。 |
| 使用历史 | 按账号和时间范围查看曲线，或清除该账号采样。 |
| 设置 | 更改刷新间隔、允许通知、测试投递或启用登录时启动。 |
| Tibo · X | 点击“立即检查”手动获取公开动态，或打开“自动检查”。启用后默认每 5 分钟一次，可输入 1 至 1440 分钟。X 提醒独立开启。 |
| 设置 → 手机推送 → 配置与状态… | 配对自己的 Worker，查看最近成功检查时间，发送测试通知。 |

账号重置时间采用系统时区，X 动态采用北京时间。缺失信息标为未知。免费镜像可能漏帖、延迟或停服，全部失败时显示异常并保留上次成功时间。规则可能漏掉图片、隐喻或依赖上下文的消息。

## Mac 休眠或关机时接收公告

按[部署指南](docs/Cloud.md)在自己的 Cloudflare 账号中启用云端监测，使用 [Workers 免费版](https://developers.cloudflare.com/durable-objects/platform/pricing/)即可。Worker 默认每 5 分钟检查一次 Tibo 的公开帖子和回复。以 SQLite 为存储的 Durable Object 负责记录推送状态和消息去重。[Bark](https://github.com/Finb/Bark) 通知包含北京时间和原文链接，无需付费 X 或大模型 API。

1. 在 iPhone 上允许 Bark 发送通知。需要[镜像到 Apple Watch](https://support.apple.com/zh-cn/108369) 时，在 iPhone 的 **Watch → 通知** 中开启 Bark。系统通常会选择其中一台设备显示通知。
2. 部署时将 Bark 设备密钥保存为 Cloudflare Worker Secret。Mac 端只需输入 Worker 地址和独立的配对密钥，两者会保存到本机钥匙串。发送测试通知后，请在设备上确认收到。
3. 要停止云端监测，请在 Cloudflare 移除定时触发器。关闭 Mac 通知或移除本机配对只影响这台 Mac。

免费消息源和推送服务没有送达时效或可用性保证，可能延迟或漏发。Worker 不接收 ChatGPT 凭据、账号额度或使用记录。个人额度是否恢复仍须由 Mac 客户端查询确认。

## 技术与隐私

[SwiftUI 和 AppKit 界面](Sources/Monitor) 通过 [Swift 核心模块](Sources/UsageCore) 与签名校验通过的官方 Codex 通信。额度读取前后校验身份。独立账号各有专属目录，凭据由 Codex 存入 macOS 钥匙串。本机默认登录仍沿用其原有凭据存储方式。

项目方不运营后端服务，无分析 SDK 或额外付费接口。官方额度查询仍需联网。公开消息客户端使用独立 HTTPS 会话，不携带账号或额度数据。[安全说明](SECURITY.md) · [架构说明](docs/Architecture.md)

## 从源码构建

安装 Xcode 命令行工具和 Swift 6，无外部 Swift 包依赖。

~~~sh
git clone https://github.com/MasterDong666/codex-usage-monitor.git
cd codex-usage-monitor
Scripts/swift.sh test
Scripts/native-checks.sh
Scripts/package.sh
Scripts/release-check.sh
open "dist/Codex Radar.app"
~~~

原生测试使用隔离目录中的虚构数据。可选的 `Scripts/live-feed.sh` 只访问公开消息源。[示例目录](Examples) 提供偏好模板和匿名额度响应，正式应用不会自动载入示例。

[贡献指南](CONTRIBUTING.md) · [发布审计](docs/Audit.md) · [MIT 许可证](LICENSE)
