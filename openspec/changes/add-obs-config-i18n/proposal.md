# Proposal

## Why

OBS 脚本属性页面的标签目前全部硬编码为英文，中文用户在配置 BVID、上传账号和 Redis 参数时需要额外理解英文术语。OBS 已经通过 `obs_get_locale()` 暴露当前界面语言，脚本可以在不修改 OBS 原生 locale 文件的情况下按语言选择内置文案。

## What Changes

- `handle_stop.py` 读取 OBS 当前 locale，自动选择中文或英文配置页文案。
- 配置页标签和动态下拉项支持 i18n：
  - `BVID to upload`
  - `Auto enqueue recordings`
  - `Upload profile`
  - `Reload profiles from config`
  - `Redis host` / `Redis port` / `Redis database`
  - `(uploader default)`、`(uploader default: <name>)`、`<uid> (not in config)`
- 当前支持 `zh-*`（使用简体中文）和 `en-*`；其他 locale 回退英文。
- 不增加语言选择属性；语言完全跟随 OBS 当前界面语言。
- 队列 JSON、Redis 键、BVID/profile 绑定和日志内容保持不变。
- 更新 OBS 文档、`MEMORY.md`、`CHANGELOG.md` 和 stub 测试。

## Capabilities

### New Capabilities

- `obs-config-i18n`: OBS 脚本配置页面根据 OBS 界面语言显示中文或英文文案，并保持现有配置项和队列行为不变。

### Modified Capabilities

无。

## Impact

- 影响脚本：`obs_scripts/handle_stop.py`、`obs_scripts/tests/test_handle_stop_stub.py`。
- 影响文档：`obs_scripts/README.md`、`MEMORY.md`、`CHANGELOG.md`，必要时同步 `docs/architecture.md`。
- 不影响：Redis 键、队列 JSON、BVID/profile 校验、cookie 解析、Node-RED flow、PowerShell 模块。
- 部署前置条件：更新后的 `handle_stop.py` 复制到 OBS 实际脚本目录并重载后生效。
