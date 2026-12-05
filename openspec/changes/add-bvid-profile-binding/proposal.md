# Proposal

## Why

一个 BVID 在 B 站只属于一个账号。当前链路虽然同时传递 `bvid` 和 `profile`，但没有校验两者是否匹配；选错 profile 时只能等 `biliup append` 失败，甚至可能造成误操作。需要把 BVID 和 profile 的绑定关系显式化，并在入队/上传前失败关闭。

## What Changes

- `profiles.json` 增加可选的 `bvidProfiles` 映射：`BVID -> UID`。
- OBS 输入 BVID 后，如果存在绑定，自动把 `Upload profile` 切换到绑定 UID；用户手选不匹配的 profile 会被纠正/阻止，停止录制时仍不匹配则跳过入队并记录日志。
- 未绑定 BVID 在 OBS 端允许继续；上传端会调用 B 站 `x/web-interface/view` 查询 `data.owner.mid`。
- 上传端解析顺序：`bvidProfiles` 映射优先；映射不存在时用任务 profile/全局默认 profile，再调用 view API 校验 owner；owner 不匹配或 API 查询失败时推入 `biliup:upload-failed`，不执行 biliup。
- 没有可用 profile、无法验证 BVID owner 时失败关闭，不再静默使用 biliup 默认 cookie。
- processing、失败列表和通知继续保留 `bvid` 和 `profile`。
- 更新 Node-RED 对接文档，但**不修改 Node-RED flow 本体**。

## Capabilities

### New Capabilities

- `bvid-profile-binding`: 定义 BVID 与 profile 的映射格式、OBS 自动选择/阻止不匹配、上传端映射优先与 view API 兜底、失败关闭和状态保留。

### Modified Capabilities

无。

## Impact

- 影响脚本：`obs_scripts/handle_stop.py`、`win_scripts/PerfectBili.Common/`、`win_scripts/upload_video.ps1`。
- 影响共享配置：`X:\record\OBS\source\.biliup\profiles.json` 增加可选 `bvidProfiles`。
- 影响网络：上传端对未绑定 BVID 调用 B 站公开 view 接口；失败时任务进入失败列表。
- 影响文档：`obs_scripts/README.md`、根 `README.md`、`docs/architecture.md`、`docs/node-red-profile.md`、`MEMORY.md`、`CHANGELOG.md`。
- 不影响：Node-RED flow 本体、Redis 键、`RenderVideo` 模块、BVID 的创建/归属（B 站侧固定）。
- 上线前置条件：Node-RED 需要按本文档实现同样的映射/API 校验后，生产直接上传才会强制绑定。
