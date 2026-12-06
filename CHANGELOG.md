# 20261206

- `Split-Video` 默认冲突策略改为 AutoRename：目标已存在时自动使用 `_v2`、`_v3` 等基名，多分段按整套文件检查，旧文件不覆盖。
- 新增 `-FailIfExists` 恢复“目标存在就报错”的旧行为；它与 `-Overwrite` 互斥，`-DryRun` 也会检查冲突。
- `Split-Video` 的 DryRun 和成功结果增加 `Renamed` 布尔值；`-OutputPath` 唯一输出文件冲突时同样改为 `_v2` 文件名。
- `RenderVideo` 模块版本提升到 1.5.0，新增 `win_scripts/RenderVideo/tests/Test-SplitVideoConflict.ps1`，更新 README、模块文档和 AGENTS 说明。
- OBS `handle_stop.py` 配置页增加自动 i18n：通过 `obs_get_locale()` 跟随 OBS 界面语言，`zh-*` 显示简体中文，其他或读取失败回退英文。
- 翻译配置页静态标签（BVID、自动入队、上传账号、重新加载、Redis host/port/database）和上传账号下拉框的默认账号/未配置账号提示；不增加语言选择设置。
- OBS 切换语言后可重新打开脚本属性或重载脚本；队列 JSON、Redis 键和 BVID/profile 绑定行为不变。
- 扩展 OBS stub 测试覆盖中英文标签、未知 locale 回退、语言切换刷新和队列 JSON 不变。
- 更新 `obs_scripts/README.md`、`MEMORY.md` 和 `docs/architecture.md` 的配置页说明。
- 新增 `node_red/` Node-RED 资产纳管：按 tab 拆分 flow、global config/subflow、uibuilder、palette 清单和 manifest；新增 Node 核心 CLI + PowerShell 导出/校验/部署/回滚入口。
- 新增 Node-RED 静态校验、Function 单元测试和 mock Admin API 部署测试；敏感值用本地 `secrets.local.json` overlay，仓库只保留占位符。
- 新增 `.opencode/skills/node-red/SKILL.md` 仓库化 runbook；未改变生产 Node-RED flow 行为。

# 20261205

- `profiles.json` 新增可选 `bvidProfiles`（BVID -> UID）：BVID 必须匹配 `^BV[0-9A-Za-z]+$`（区分大小写），UID 必须在 `profiles` 中；非法键、未知 UID、重复键忽略并记录日志。
- OBS `handle_stop.py` 加载 `bvidProfiles`：已绑定 BVID 自动切换 `upload_profile`，手选不匹配时纠正；停止录制仍不匹配时只更新 `obs:record=stop`，不自动入队并记录 BVID、绑定 UID、当前 UID。BVID 可清空，不再残留旧绑定。
- `PerfectBili.Common` 1.1.6：`Read-BiliupProfileConfig` 返回并校验 `BvidProfiles`；`Resolve-BiliupProfile` 增加 `-Bvid`、绑定优先、任务 profile 不一致或 BVID 无 effective profile 时抛错，返回对象增加 `BvidBound`；新增 `Get-BiliupBvidOwner` 调用 B 站 view API 校验 `data.owner.mid`，支持可选 cookie 和 PowerShell 5.1 TLS 1.2。
- `upload_video.ps1` 传入任务 BVID；未绑定 BVID 在设置 processing 和调用 biliup 前调用 `Get-BiliupBvidOwner`，owner 不一致、API 失败或无 effective profile 时保留原始任务 JSON 并推入 `biliup:upload-failed`。
- 新增 `obs_scripts/tests/test_handle_stop_stub.py`，覆盖绑定命中、手选纠正、停止阻止、未绑定允许、清空 BVID 和非法/重复映射。
- 更新 `docs/profiles.example.json`、OBS/Windows README、架构文档和 Node-RED 对接说明；Node-RED flow 本体未修改，生产直接上传在 flow 更新前仍不校验 BVID/profile。
- 新增插件总开关 `biliup:plugin-enabled`：`handle_stop.py` 在录制停止时检查开关，停用或读取失败时不自动入队；关闭插件总开关时上传端也视为上传停用。
- 新增上传总开关 `biliup:upload-enabled`：上传端在每次 `BLPOP` 前检查有效上传状态，停用时不消费任务；有效状态为插件总开关 AND 上传总开关。
- 新增 `win_scripts/plugin_switch.ps1` 和 `win_scripts/upload_switch.ps1`，默认 `-Status`，支持 `-On` / `-Off`、Redis 连接覆盖和 `-DryRun`。
- `upload_video.ps1` 改为 5 秒超时轮询并在每轮检查开关，开关关闭时任务保留在队列中。
- `PerfectBili.Common` 新增开关读取函数（`Get-PluginSwitchState`、`Test-PluginEnabled`、`Get-UploadSwitchState`、`Test-UploadEnabled`）和 profile 函数（`Test-UploadProfileName`、`Read-BiliupProfileConfig`、`Resolve-BiliupProfile`），模块版本提升到 1.1.5。
- OBS 属性面板新增本地自动入队开关 `plugin_enabled`；profile 名单改为读取 `<SOURCE_DIR>\.biliup\profiles.json`，下拉框显示 B 站用户名，支持 `Reload profiles from config`。
- OBS 选择 profile 后队列 JSON 增加可选 `profile` 字段（B 站 UID）；选择 `(uploader default)` 时保持旧格式。
- `enqueue_render.ps1` 和 `Add-UploadQueue` 支持 `-Profile`，`profile` 是保留字段；`upload_video.ps1` 按共享 `profiles.json` 的默认/白名单和 `biliup-<UID>.json` 选择 cookie，未知账号失败关闭。
- 修复 `enqueue_render.ps1` 的 `Files` 参数绑定，拖拽/位置参数和 `-Profile` 可同时使用。
- 修复 Windows PowerShell 5.1 通过 `-File` 启动时参数默认值里的 `$PSScriptRoot` 为空的问题，配置文件路径改在脚本体内解析。
- 新增 `docs/profiles.example.json`、`docs/node-red-profile.md`；全局 profile 配置位于 `<SOURCE_DIR>\.biliup\profiles.json`，登录状态位于 `.biliup\auth\biliup-<UID>.json`；Node-RED `biliup 直传 v2` 尚未更新，profile 选账号需等时间窗口后才在生产生效。
- 新增 `docs/node-red-switches.md`；Node-RED 开关同样需要等时间窗口后更新 flow。

# 20261114

- `Add-UploadQueue` 默认改为 `-QueueKey biliup:render-list`、`-FileNameStyle Leaf`，source/拆分文件统一走 Node-RED `biliup 直传 v2`。
- 禁用了旧的 `biliup:upload-list` Node-RED flow；不再使用 `输出` 目录里的旧 `biliup-cli 0.2.4` 和旧 cookies。
- `Add-UploadQueue` 队列项默认只写 `filename` 和 `bvid`，不再写 Windows 的 `X:\...` `path` 字段；需要附加字段时用 `-Metadata`。
- `Split-Video -OnlyInner` 恰好两个时间点时增加 `-ss`/`-t` 快速路径，不再先处理整个文件。
- segment muxer 没有 `total_size` 时进度显示 `size=N/A`，不再显示 `0kB`。
- `Split-Video` 新增 `-OutputPath` / `-OutputFile`，可在只有一个输出文件时指定完整文件名。
- `RenderVideo` 模块版本提升到 1.4.0，`PerfectBili.Common` 模块版本提升到 1.1.3。
- 补充直接上传流程、`SOURCE_DIR` 和 Redis 排查说明。

# 20261113

- `PerfectBili.Common` 新增 `Add-UploadQueue`，支持 `Split-Video` / `Invoke-VideoRender` 管道入队。
- `Invoke-RedisCli` 支持 `-RedisPort` / `-RedisDatabase`，并固定 UTF-8 输入。
- `PerfectBili.Common` 模块版本提升到 1.1.0。

# 20261103

- `Split-Video` 新增 `-OnlyInner`（别名 `-ExcludeEnds`）：只输出内部区间，不输出 0→t1 和 tN→end。
- `RenderVideo` 模块版本提升到 1.3.0。

# 20261031

- 抽出 `RenderVideo` 模块：编码、快速拆分、媒体信息、环境检查、实时进度。
- `render_video.ps1` 迁移到模块，配置外置到 `render.config.psd1`。
- `upload_video.ps1` 配置外置到 `upload.config.psd1`，失败任务进入 `biliup:upload-failed`。
- 新增 `PerfectBili.Common` 公共模块，统一日志、通知和 Redis CLI。
- 新增 `enqueue_render.ps1`，拖拽 `.bat` 改为调用它。
- PowerShell 脚本统一 UTF-8 with BOM；整理 `docs/` 和 README。

# 20250817
obs 启动脚本时报错了
`CDLL(find_library("obs"))`，所以改成 `CDLL("obs")` 即可

[Python Scripting - Pulling audio source information](https://obsproject.com/forum/threads/python-scripting-pulling-audio-source-information.142254/)
