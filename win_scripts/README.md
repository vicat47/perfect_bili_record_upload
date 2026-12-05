# Windows 脚本

## 依赖

- Windows PowerShell 5.1 或 PowerShell 7+
- ffmpeg / ffprobe（`Test-RenderEnvironment` 会检查 NVENC）
- redis-cli
- biliup（上传端）

## 初始化配置

```powershell
Copy-Item .\render.config.example.psd1 .\render.config.psd1
Copy-Item .\upload.config.example.psd1 .\upload.config.psd1
# 然后编辑两个配置文件
```

`render.config.psd1` 和 `upload.config.psd1` 已被 `.gitignore` 忽略，不会提交。

通知统一使用 `{ "target": "...", "content": "..." }` JSON，`NotifyUrl` 填完整的 webhook 地址。

## 插件与上传开关

两个 Redis String 开关控制自动化边界，缺失或 `1` 启用，`0` / `false` / `off` 停用：

| 键 | 作用 | 关闭后的行为 |
| --- | --- | --- |
| `biliup:plugin-enabled` | OBS 插件总开关 | OBS 仍录制并更新 `obs:record`，但停止自动入队；上传端也视为上传停用 |
| `biliup:upload-enabled` | 上传总开关 | 上传端不消费任务，任务在队列中累积 |

有效上传状态是 `biliup:plugin-enabled AND biliup:upload-enabled`。插件总开关直接控制 OBS 自动入队，上传开关直接控制上传；插件总开关关闭时上传端也视为上传停用。录制、手动入队和渲染不受影响。

```powershell
# 查询（默认就是 -Status）
.\plugin_switch.ps1
.\upload_switch.ps1

# 关闭 OBS 自动入队；上传也会被视为停用
.\plugin_switch.ps1 -Off

# 只关闭上传，录制/手动入队/渲染继续
.\upload_switch.ps1 -Off

# 恢复
.\plugin_switch.ps1 -On
.\upload_switch.ps1 -On
```

两个脚本默认读取 `render.config.psd1`，可用 `-RedisHost` / `-RedisPort` / `-RedisDatabase` / `-RedisCliPath` 覆盖，支持 `-DryRun` 预览写入。上传机只部署了 `upload.config.psd1` 时，可加 `-ConfigPath .\upload.config.psd1`。

**注意**：当前生产上传由 NAS 上的 Node-RED `biliup 直接 v2` flow 完成，该 flow 尚未检查开关。Node-RED 更新前，`upload_switch.ps1 -Off` 不会停止生产上传；插件总开关只能阻止 OBS 新增任务，已入队任务仍会被上传。对接契约见 [`../docs/node-red-switches.md`](../docs/node-red-switches.md)。

OBS 属性面板还提供本地自动入队开关和 profile 选择，说明见 [`../obs_scripts/README.md`](../obs_scripts/README.md)。

## Profile 与上传账号

profile 使用 B 站 UID 字符串，例如 `123456789`。OBS、上传端和 Node-RED 共享同一份手动维护的配置：

```text
X:\record\OBS\source\.biliup\profiles.json
```

格式和示例见 [`../docs/profiles.example.json`](../docs/profiles.example.json)：

```json
{
  "version": 1,
  "defaultProfile": "123456789",
  "profiles": [
    { "uid": "123456789", "name": "主账号" }
  ],
  "bvidProfiles": {
    "BV1xxxxxxxxx": "123456789"
  }
}
```

`bvidProfiles` 是可选映射，键为 BVID（`^BV[0-9A-Za-z]+$`，区分大小写），值为 `profiles` 中已有的 UID。没有该字段或为空时，所有 BVID 都走 view API 校验。

`upload.config.psd1` 中配置：

```powershell
ProfileConfigPath = 'X:\record\OBS\source\.biliup\profiles.json'
CookieDirectory   = 'X:\record\OBS\source\.biliup\auth'
# 可选：特殊账号显式映射
# Profiles = @{ '123456789' = @{ CookieFile = '...\cookies.json' } }
```

解析规则：

1. 先查 `bvidProfiles`：BVID 有绑定时必须使用绑定 UID；任务没有 profile 时自动使用绑定 UID，任务 profile 与绑定不一致时失败关闭。
2. BVID 未绑定时使用任务 profile；没有则使用全局 `defaultProfile`。
3. BVID 存在但没有 effective profile 时失败关闭，不会静默回退 biliup 默认 `cookies.json`。
4. 未绑定 BVID 由 `Get-BiliupBvidOwner` 调用 `https://api.bilibili.com/x/web-interface/view?bvid=<BVID>` 查询 `data.owner.mid`；owner 与 effective profile 不一致、API 失败、返回非 0 或缺少 owner 时失败关闭。
5. cookie 先查本地 `Profiles.<UID>.CookieFile`，否则用 `<CookieDirectory>\biliup-<UID>.json`。
6. 全局白名单存在时，不在列表中的 UID 失败关闭；cookie 缺失、UID 非法也失败关闭，绝不换账号。

`upload_video.ps1` 会把 effective UID 写入 `biliup:processing:uploading`，并在通知里带上 profile。API 校验失败、owner 不一致或没有 effective profile 时，在设置 processing 和调用 biliup 之前抛出异常，原始任务 JSON 推入 `biliup:upload-failed`。

`Resolve-BiliupProfile` 返回对象的 `BvidBound` 表示是否命中了显式绑定；`Get-BiliupBvidOwner` 返回 owner UID 字符串，可传入 effective profile 的 cookie 文件提高未公开/审核中稿件的可读性。两者都已在 `PerfectBili.Common` 1.1.6 中导出，日志只记录 BVID、UID 和 cookie 路径，不记录 cookie 内容。只有没有 `bvid` 的历史任务才保留 legacy 回退；`Add-UploadQueue` 和 `enqueue_render.ps1` 强制要求 BVID，`upload_video.ps1` 也会拒绝空 BVID。

手工入队可以显式传 UID：

```powershell
.\enqueue_render.ps1 'D:\record\a.mkv' -Profile 123456789
```

不传 `-Profile` 时不写 `profile`，由上传端全局默认决定账号。

## 渲染端

```powershell
# 检查配置、ffmpeg、redis-cli，不连接 Redis
.\render_video.ps1 -ValidateOnly

# 常驻，等待新任务
.\render_video.ps1 -waitForNewTask

# 处理当前队列，空闲 5 秒后退出
.\render_video.ps1

# 不推上传队列
.\render_video.ps1 -noUpload

# 关闭 ffmpeg 进度行
.\render_video.ps1 -noProgress
```

`-shutdown` 会在队列处理完（通常配合不带 `-waitForNewTask` 使用）后执行 `shutdown.exe -f -s -t 60`。

## 上传端

```powershell
.\upload_video.ps1 -ValidateOnly
.\upload_video.ps1
```

当前上传由 NAS 上的 Node-RED `biliup 直接 v2` 流程处理，从 `biliup:render-list` 阻塞取任务。旧的 `biliup:upload-list` 流程已禁用；`upload_video.ps1` 仅保留作历史备用。

`upload_video.ps1` 每轮 `BLPOP` 前检查 `biliup:plugin-enabled` 和 `biliup:upload-enabled`，任一停用时不消费任务；使用 5 秒超时轮询，开关恢复后自动继续。

## 加入上传队列

把视频文件拖到 `append_render_redis.bat`，或者在 PowerShell 中：

```powershell
.\enqueue_render.ps1 'D:\record\a.mkv'
.\enqueue_render.ps1 'D:\record\a.mkv' -Profile 123456789
.\enqueue_render.ps1 'D:\record\a.mkv', 'D:\record\b.mkv' -DryRun
```

`bvid.txt` 放在本目录，内容为目标 BVID，例如：

```text
BV1xxxxxxxxx
```

拖拽脚本只是调用 `enqueue_render.ps1`，Redis 地址来自 `render.config.psd1`，不再需要 `REDIS_ADDRESS` 环境变量。当前 `biliup:render-list` 由 Node-RED `biliup 直接 v2` 直接上传，不再经过 Windows 渲染 worker。

## RenderVideo 模块

模块可以单独导入，用于编码或快速拆分：

```powershell
Import-Module .\RenderVideo\RenderVideo.psd1

# 编码
Invoke-VideoRender -InputPath .\a.mkv -OutputPath .\out\a.mp4 -FastStart

# 按 10:00 / 20:00 拆分
Split-Video -InputPath .\a.mkv -TimePoint 10:00, 20:00

# 只输出 10:00-20:00（不输出开头和结尾）
Split-Video -InputPath .\a.mkv -TimePoint 10:00, 20:00 -OnlyInner

# 检查环境
Test-RenderEnvironment | Format-List
```

默认显示 ffmpeg 风格进度；`-NoProgress` 关闭。完整参数见 [`RenderVideo/README.md`](RenderVideo/README.md)。

### 拆分/渲染后入队

`Add-UploadQueue` 在 `PerfectBili.Common` 中，支持管道接 `Split-Video` / `Invoke-VideoRender`：

```powershell
Import-Module .\RenderVideo\RenderVideo.psd1
Import-Module .\PerfectBili.Common\PerfectBili.Common.psd1

Split-Video -InputPath .\a.mkv -TimePoint 10:00, 20:00 |
    Add-UploadQueue -Bvid BV1xxxxxxxxx -Profile 123456789 -RedisHost 127.0.0.1
```

- 每个产物生成一条 JSON，按分段编号顺序 `RPUSH` 到 `biliup:render-list`（`Add-UploadQueue` 的默认队列）。
- 队列项默认只有 `filename` 和 `bvid`；传 `-Profile` 时增加 `profile` UID；需要额外字段时用 `-Metadata`，例如 `-Metadata @{ path = '/mnt/record/OBS/source/a_split_1.mkv' }`。`-Metadata` 不能覆盖 `filename` / `bvid` / `profile`。
- `filename` 默认写文件名（`-FileNameStyle Leaf`）。NAS 上的 Node-RED 上传流程只接受文件名，不接受 `X:\...` 绝对路径；需要绝对路径时显式加 `-FileNameStyle FullName`。
- 拆分产物需要放在上传流程的 `SOURCE_DIR`（默认 `/mnt/record/OBS/source`，Windows 侧是 `X:\record\OBS\source`）下，否则上传端找不到文件。
- `-WhatIf` 只显示队列项，不连接 Redis；`-PassThru` 返回每条队列项。
- 入队失败后可以只重试入队，不用重新拆分：

```powershell
$result = Split-Video -InputPath .\a.mkv -TimePoint 10:00, 20:00
$result | Add-UploadQueue -Bvid BV1xxxxxxxxx -RedisHost 127.0.0.1
```

## Redis 键

| 键 | 用途 |
| --- | --- |
| `biliup:render-list` | 待上传任务（Node-RED direct flow，可带 B 站 UID profile） |
| `biliup:plugin-enabled` | 插件总开关，控制 OBS 自动入队；关闭时上传也视为停用 |
| `biliup:upload-enabled` | 上传总开关，控制上传端是否消费任务 |
| `biliup:processing:rendering` | 当前渲染任务（保留） |
| `biliup:upload-list` | 旧渲染输出队列（已禁用） |
| `biliup:processing:uploading` | 当前直接上传任务 |
| `biliup:render-failed` | 渲染失败任务 |
| `biliup:upload-failed` | 上传失败任务 |

## 常见问题

- **找不到 ffmpeg / NVENC**：运行 `Test-RenderEnvironment`；确认 ffmpeg 带 `h264_nvenc`，并且驱动支持 NVENC。
- **Redis 连不上**：先运行 `redis-cli -h <host> PING`。
- **脚本无法执行**：设置执行策略，例如 `Set-ExecutionPolicy -Scope CurrentUser RemoteSigned`。
- **中文乱码**：`.ps1/.psm1/.psd1` 使用 UTF-8 with BOM；`.bat` 使用 ASCII/CRLF；Redis 读写由 `Invoke-RedisCli` 固定 UTF-8。
- **拆分时间不准**：`Split-Video` 使用 `-c copy`，只能按关键帧切；需要精确切点请重新编码。

更多设计说明见 [`../docs/architecture.md`](../docs/architecture.md)、[`../docs/render-video-module.md`](../docs/render-video-module.md) 和 [`../docs/node-red-switches.md`](../docs/node-red-switches.md)。
