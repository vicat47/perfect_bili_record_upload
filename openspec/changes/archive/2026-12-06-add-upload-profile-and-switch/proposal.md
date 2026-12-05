# Proposal

## Why

队列任务需要携带 B 站 UID，上传端才能按账号选择 biliup cookie。OBS 侧已经通过 `add-obs-plugin-controls` 从共享 `profiles.json` 读取 profile 名单并写入 UID；本变更负责其余 PowerShell 入队入口、渲染透传和上传端账号映射。

## What Changes

- 队列任务 JSON 支持可选 `profile` 字段，值为 B 站 UID；空值省略，旧任务保持兼容。
- 共享 `profiles.json` 提供全局 `defaultProfile` 和 profile 白名单；上传端默认读取 `X:\record\OBS\source\.biliup\profiles.json`（NAS 对应 `/mnt/record/OBS/source/.biliup/profiles.json`），可用 `ProfileConfigPath` 覆盖。
- `enqueue_render.ps1` 和 `Add-UploadQueue` 支持写入 `profile`；`profile` 是 `Add-UploadQueue` 的保留字段，不能被 `-Metadata` 覆盖。
- 上传端按 `Profiles.<UID>.CookieFile` 或 `<CookieDirectory>/biliup-<UID>.json` 解析 biliup cookie，执行 `biliup -u <cookie> append ...`。
- 任务没有 profile 时使用全局 `defaultProfile`；全局配置缺失或没有默认值时回退 biliup 默认 `cookies.json`。
- profile 不在全局白名单、cookie 缺失或 profile 非法时失败关闭，推入 `biliup:upload-failed`，绝不换账号。
- `render_video.ps1` 在渲染状态、上传任务和通知中透传 profile，无 profile 时行为不变。
- 新增 Node-RED profile 对接说明，但**本次不访问、不修改 Node-RED flow**。

## Capabilities

### New Capabilities

- `upload-profile`: 定义队列任务中的可选 `profile` 字段、共享配置读取、PowerShell 入队入口写入规则，以及上传端按 UID 选择 biliup 账号、失败关闭和状态透传的行为。

### Modified Capabilities

无。

## Impact

- 影响脚本：`win_scripts/enqueue_render.ps1`、`win_scripts/render_video.ps1`、`win_scripts/upload_video.ps1`、`win_scripts/PerfectBili.Common/`。
- 影响配置：`render.config.example.psd1`、`upload.config.example.psd1`，新增共享 `profiles.json` 示例和说明；真实配置和 cookie 不提交。
- 影响 Redis 契约：新增可选队列字段 `profile`，不新增开关键。
- 影响文档：根 `README.md`、`docs/architecture.md`、`win_scripts/README.md`、`CHANGELOG.md`，新增 Node-RED profile 对接说明。
- 不影响：OBS 属性面板（已由 `add-obs-plugin-controls` 交付）、Node-RED flow 本体、`docker/uploader` legacy、`RenderVideo` 模块、已交付的插件/上传开关行为。
- 上线前置条件：Node-RED `biliup 直接 v2` flow 更新并部署后，profile 选账号才会在生产直接上传链路生效。
