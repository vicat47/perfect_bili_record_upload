# Proposal

## Why

当前要暂停自动上传，只能停掉上传 worker 或禁用 Node-RED flow；要暂停 OBS 自动入队，只能卸载/关闭 OBS 脚本。缺少分层开关，无法在保留录制和渲染的前提下分别控制“插件是否自动产生任务”和“是否自动上传”。

## What Changes

- 新增插件总开关 Redis 键 `biliup:plugin-enabled`：控制 OBS `handle_stop.py` 是否在录制停止时自动入队。缺失或 `1` 启用，`0` 停用（兼容 `false` / `off`）。
- 新增上传总开关 Redis 键 `biliup:upload-enabled`：控制上传端是否消费任务。缺失或 `1` 启用，`0` 停用（兼容 `false` / `off`）。
- 插件总开关关闭时，上传总开关 SHALL 视为关闭；即使 `biliup:upload-enabled` 为 `1`，上传端也不消费任务。
- 关闭开关不影响 OBS 录制、手动入队（`enqueue_render.ps1`、`Add-UploadQueue`）和渲染 worker；任务可以在队列中累积。
- 新增 `win_scripts/plugin_switch.ps1` 和 `win_scripts/upload_switch.ps1`，均默认 `-Status`，支持 `-On` / `-Off`，Redis 配置默认读取 `render.config.psd1`。
- `PerfectBili.Common` 增加开关读取 helper，`upload_video.ps1` 在每次 `BLPOP` 前检查有效上传状态，并改为 5 秒超时轮询。
- 新增 Node-RED 开关对接说明，但**本次不访问、不修改 Node-RED flow**；线上上传端仍需等时间窗口更新后才遵守上传开关。
- 上一期规划的 profile 账号标识变更暂缓，本变更不包含 `profile` 字段和账号解析。

## Capabilities

### New Capabilities

- `plugin-switch`: 定义插件总开关的 Redis 契约，以及 OBS 自动入队在启用、停用和读取失败时的行为。
- `upload-switch`: 定义上传总开关的 Redis 契约、与插件总开关的层级关系、上传端的消费控制和开关管理脚本。

### Modified Capabilities

无。本仓库此前没有已归档的 OpenSpec 主 spec。

## Impact

- 影响脚本：`obs_scripts/handle_stop.py`、`win_scripts/upload_video.ps1`、`win_scripts/PerfectBili.Common/`，新增 `win_scripts/plugin_switch.ps1`、`win_scripts/upload_switch.ps1`。
- 影响 Redis：新增 `biliup:plugin-enabled`、`biliup:upload-enabled` 两个字符串键；不改变队列 JSON。
- 影响配置：`render.config.example.psd1` 增加可选的 `RedisPort` / `RedisDatabase` / `RedisCliPath` 说明；真实配置不提交。
- 影响文档：根 `README.md`、`docs/architecture.md`、`win_scripts/README.md`、`obs_scripts/README.md`、`CHANGELOG.md`，新增 `docs/node-red-switches.md`。
- 不影响：Node-RED flow 本体、`docker/uploader` legacy、`RenderVideo` 模块、profile 相关队列字段。
- 上线前置条件：上传开关要在生产直接上传链路生效，必须先更新 Node-RED `biliup 直接 v2` flow；插件总开关对 OBS 自动入队的影响在 OBS 脚本部署后生效，但已入队任务仍会被旧 flow 上传。
