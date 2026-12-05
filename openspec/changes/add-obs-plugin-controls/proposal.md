# Proposal

## Why

OBS 当前的 profile 名单是属性面板里手动填写的逗号列表，OBS 和上传端各维护一份，容易漂移，也无法显示 B 站用户名。OBS 可以读取自己的录制产出目录，因此可以把 profile 名单放到该目录下的共享 `profiles.json`，让 OBS 直接显示用户名，并为上传端和 Node-RED 提供同一份白名单和默认账号。

## What Changes

- OBS 从 `<录制产出目录>\.biliup\profiles.json` 读取 profile 配置；Windows 当前路径为 `X:\record\OBS\source\.biliup\profiles.json`，NAS 对应 `/mnt/record/OBS/source/.biliup/profiles.json`。
- `profiles.json` 由用户手动维护，包含 `defaultProfile` 和 `profiles` 数组；每项包含 B 站 UID 和显示名。
- 删除 OBS 属性面板的 `profile_choices` 手动名单；`upload_profile` 下拉框改为从全局配置生成，显示 `用户名 (UID)`，并保留 `(uploader default)`。
- 增加“Reload profiles from config”按钮；手动修改 `profiles.json` 后可重新读取，不必重启 OBS。
- OBS 只读全局配置；配置缺失、损坏、字段非法或默认 UID 不在列表中时记录日志并降级，不影响录制。
- 选择 profile 时队列 JSON 继续写可选 `profile` 字段；不选择时不写。
- 本地自动入队开关与 Redis `biliup:plugin-enabled` 的 AND 关系不变。
- 上传端账号映射和 Node-RED flow 不在本变更内；它们读取同一份全局配置的契约由 `add-upload-profile-and-switch` 负责。

## Capabilities

### New Capabilities

- `obs-plugin-controls`: 定义 OBS 属性面板中的本地自动入队开关、全局 profile 配置读取、用户名下拉选择和入队 JSON 行为。

### Modified Capabilities

无。

## Impact

- 影响脚本：`obs_scripts/handle_stop.py`。
- 新增共享文件约定：`X:\record\OBS\source\.biliup\profiles.json`；仓库只提供示例和文档，不提交真实配置。
- 影响文档：`obs_scripts/README.md`、根 `README.md`、`docs/architecture.md`、`docs/node-red-switches.md`、`MEMORY.md`、`CHANGELOG.md`。
- 不影响：Redis 开关语义、队列基础字段 `filename` / `bvid`、Node-RED flow 本体、`RenderVideo` 模块。
- 兼容性：OBS 本地开关默认开启、profile 默认 `(uploader default)`；旧的手动 `profile_choices` 设置被忽略，不再显示。
