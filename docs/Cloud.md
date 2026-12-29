# 手机推送 · Cloud alerts

在自己的 Cloudflare 免费账户中运行一个小型 Worker。Mac 关机、休眠或断网时，Worker 仍会检查 Tibo 的公开帖子和回复。单独配对手机推送无需登录 ChatGPT，也无需购买 X API。未部署时，Mac 端原有的额度查询和本机提醒照常工作。

[English setup](#english-setup) · [故障排查](#故障排查) · [隐私边界](../SECURITY.md)

<p><img src="images/phone-pairing.png" width="390" alt="手机推送配对界面，匿名演示"><br><img src="images/phone-status.png" width="390" alt="匿名演示的云端检查和投递状态"></p>

*界面示例使用隔离测试数据。*

## 1. 准备 iPhone

- 安装 [Bark](https://apps.apple.com/cn/app/id1403753865)，打开并允许通知。只使用默认的 api.day.app 服务。从首页地址取域名后第一个路径段作为设备密钥。例如在 `https://api.day.app/<设备密钥>/标题/正文` 中只取 `<设备密钥>` 里面的值。
- 若使用 Apple Watch，在 iPhone 的 **Watch → 通知** 中为 Bark 开启镜像。戴好并解锁手表，锁定 iPhone 后测试。根据 [Apple 的通知路由说明](https://support.apple.com/zh-cn/108369)，通常只在其中一台设备上提醒。专注模式、静音、网络和时效性通知设置都会影响提醒。
- 设备密钥可用于向该设备发通知。请勿公开地址、截图或终端记录。

## 2. 部署自己的 Worker

需要 Node.js 22.19 或更新的兼容版本、npm 和一个 [Cloudflare](https://dash.cloudflare.com/) 免费账户。以下命令在 macOS 终端执行。已下载源码的用户直接进入项目的 cloud 目录。只需运行 Worker，无需编译 Mac 应用。

~~~sh
git clone --branch v1.1.0 --depth 1 https://github.com/MasterDong666/codex-usage-monitor.git
cd codex-usage-monitor/cloud
node --test test/*.test.mjs
npx --yes wrangler@4.177.0 login --use-keyring
npx --yes wrangler@4.177.0 whoami
npx --yes wrangler@4.177.0 deploy --dry-run
npx --yes wrangler@4.177.0 deploy --keep-vars
~~~

确认使用 **Workers Free**。若同一账户已有其他名为 `codex-radar-notifier` 的服务，请在部署前修改 [wrangler.jsonc](../cloud/wrangler.jsonc) 的 name。第一次使用时按提示创建 workers.dev 子域名。记下输出的 HTTPS 根地址。无需开通付费计划、绑定自有域名、创建 KV 或外部数据库。使用已有部署时保留 Durable Object 绑定和迁移记录。

默认每五分钟运行一次，一天约 288 次。使用 [SQLite Durable Object 免费层](https://developers.cloudflare.com/durable-objects/platform/pricing/) 持久保存去重与重试状态。额度与同一账户的其他服务共享。请保持免费计划，留意 [Workers 限额](https://developers.cloudflare.com/workers/platform/limits/)。免费额度耗尽会影响服务。首次部署或更改 [Cron](https://developers.cloudflare.com/workers/configuration/cron-triggers/) 后最多可能等约 15 分钟才生效。

## 3. 配置两个独立的 Secret

在 Cloudflare 控制台选择 **Workers & Pages → 你的 Worker → Settings → Variables and Secrets**。添加以下两项，类型都选 **Secret**，保存并部署。也可在 cloud 目录分别执行下面的命令，在隐藏输入提示中粘贴对应的值。不要将值直接写在命令、代码或配置文件中。

| Secret | 内容 | 仅用于 |
| --- | --- | --- |
| `BARK_KEY` | Bark 设备密钥，8–128 位字母、数字、下划线或短横线 | Worker 向 Bark 发送通知 |
| `RADAR_TOKEN` | 独立随机的 32 字节，编码为 64 个小写十六进制字符 | Mac 访问你自己的 Worker |

~~~sh
npx --yes wrangler@4.177.0 secret put BARK_KEY
npx --yes wrangler@4.177.0 secret put RADAR_TOKEN
~~~

可在密码管理器中生成和保管配对密钥。另一种方法是先停用剪贴板记录和跨设备剪贴板，在单独的终端窗口执行 `openssl rand -hex 32 | tr -d '\n' | pbcopy`。该命令仅把随机值放入剪贴板，不在终端显示。粘贴同一个值到 Cloudflare 的 RADAR_TOKEN 和 Mac 配对框，完成后执行 `pbcopy < /dev/null` 清空当前剪贴板。丢失时生成新值并重新配对。

## 4. 配对和验证

1. 打开 **设置 → 手机推送 → 配置与状态…**。先输入自己的 HTTPS 根地址，格式为 `https://<服务名>.<子域名>.workers.dev`，再粘贴 RADAR_TOKEN，点击 **验证并保存**。只接受这种域名格式，且拒绝重定向。更改地址会清空密钥输入框。
2. 点击 **发送测试通知**。Bark 接受请求后还需在设备上确认实际收到。测试不会伪造额度重置或消耗 Codex 额度。两次测试至少间隔 30 秒。
3. 等待定时器启用后，间隔几分钟点击 **刷新状态**。最近检查和最近成功时间应自动前进。刷新状态只读云端记录。手机端无需等待 Mac 运行或保持配对。
4. 首轮只推送最近 5 分钟内的消息，避免历史刷屏。支持预告、已完成、额度调整。同一条帖子可能同时包含两个事件。可明确解析的时间转为北京时间，无法确认时显示未知。点击公告可访问对应 X 原文。已完成只表示公开宣布，个人恢复情况以 Mac 端官方读数为准。

## 故障排查

| 现象 | 处理 |
| --- | --- |
| 等待首次检查 | 查看 Cloudflare 的 Cron Triggers 是否显示 `*/5 * * * *`，等待调度传播。 |
| 无法连接或认证失败 | 确认网络能访问 workers.dev，等待新域名的 TLS 证书生效，核对服务地址和配对密钥。切勿关闭证书验证。 |
| 配置不完整或推送失败 | 核对 BARK_KEY 仅包含设备密钥，重新保存 Secret，稍候再测。检查 Bark 权限和设备联网情况。 |
| 消息源异常或状态过期 | 查看最近成功时间。免费镜像可能限流、延迟、漏帖或停止服务，下一轮自动重试。 |
| 想换手机或停用 | 在 Cloudflare 更新 BARK_KEY。移除 Mac 配对只删除本机钥匙串记录。暂停服务请移除 Cron 触发器，彻底停用请在 Cloudflare 删除 Worker 及相应 Durable Object 数据。 |

更新时使用新版本的 cloud 目录和原 Worker 名称，执行 `npx --yes wrangler@4.177.0 deploy --keep-vars`。泄露时请立即更换对应 Secret，并在 Bark 端重置受影响的设备密钥。不要分享原始部署日志或未脱敏的配置截图。

## English setup

1. Install [Bark](https://github.com/Finb/Bark) on iPhone and enable notifications. For [Apple Watch mirroring](https://support.apple.com/en-us/108369), enable Bark in Watch → Notifications. Apple normally chooses one device. Lock the phone and wear an unlocked watch to check routing.
2. Use your own Workers Free account. Run the clone, test, login and deploy commands in section 2. Check the account and choose a unique Worker name **before** deploying. Register a workers.dev subdomain if prompted. Note the resulting HTTPS origin. No paid API, custom domain or external database is required.
3. Use the Cloudflare dashboard’s [Secrets](https://developers.cloudflare.com/workers/configuration/secrets/) or the hidden prompts in section 3. Set BARK_KEY to just the device key from the first path segment of your api.day.app address. Generate and save a separate random 32-byte RADAR_TOKEN encoded as 64 lowercase hex digits. Never commit either value.
4. Open **设置 → 手机推送 → 配置与状态…**, enter your own workers.dev origin and RADAR_TOKEN, then select **验证并保存**. Click **发送测试通知** and verify delivery on the device. Refresh status using **刷新状态**. Cron propagation can take up to 15 minutes. A test acknowledgement means the gateway accepted the request.
5. The five-minute poller reads public posts and replies, including reset forecasts, completion reports and quota adjustments. Alerts use Beijing time and link to the original. Initial import suppresses posts more than five minutes old. Free providers may omit or delay events. A completion notice cannot establish your personal balance.
6. Unpairing only removes the local Keychain item. Remove the trigger to pause polling. Delete the Worker and associated storage to uninstall. Rotate a compromised device key with Bark and replace affected secrets on Cloudflare. Keep the same Worker name and bindings when updating.

See [architecture](Architecture.md) for delivery semantics and [security](../SECURITY.md) for information visible to service providers.
