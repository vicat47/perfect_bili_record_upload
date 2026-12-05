# Design

## Context

当前 OBS `handle_stop.py` 在录制停止时直接把任务推入 `biliup:render-list`，生产上传由 NAS 上的 Node-RED `biliup 直接 v2` flow 完成。仓库内没有任何暂停入口：停 OBS 脚本会影响录制侧自动化，停上传 worker 又不影响 Node-RED。上一期规划的 `profile` 账号标识变更已暂缓，本次不改变队列 JSON。

本次只新增两个 Redis 开关及其仓库侧实现，先保证“缺失即启用”，让现有部署在未写键时行为完全不变。生产上传开关要真正生效，仍需后续 Node-RED 时间窗口。

## Goals / Non-Goals

**Goals:**

- 用 `biliup:plugin-enabled` 控制 OBS 自动入队，关闭后不必卸载 OBS 脚本。
- 用 `biliup:upload-enabled` 控制上传消费，并与插件总开关形成明确的优先级。
- 提供两个可查询、可切换的中文 CLI 脚本和共享开关读取逻辑。
- 写清 Node-RED 后续对接契约，但不修改 flow。

**Non-Goals:**

- 本次不访问、不修改、不部署 Node-RED flow。
- 不实现 `profile` 字段、账号映射或 biliup `-u` 选择；相关变更保留为独立草案。
- 不改变队列 JSON、不新增自动重试、不改变 `biliup:upload-list` 的历史定位。
- 不修改 `RenderVideo`、`docker/uploader` 或旧 `biliup:upload-list` flow。

## Decisions

### 1. 两个独立键，插件总开关优先

- `biliup:plugin-enabled`：OBS 插件总开关，控制录制停止时是否自动入队。
- `biliup:upload-enabled`：上传开关，控制上传端是否消费任务。
- 有效上传状态 = 插件总开关 AND 上传开关。

用户选择“插件总开关关闭时上传也视为关闭”，因此上传端必须同时读两个键。插件总开关只直接控制 OBS 入队，不阻止手动入队和渲染；手动入队产生的任务会在上传开关关闭时留在队列里。

选择两个键而不是一个复合键，是为了让运维能分别查看“插件是否自动产生任务”和“上传是否消费”；状态脚本可以同时展示两者和最终有效状态。

### 2. 取值语义：缺失即启用，显式停用

两个键都采用同一套归一化规则：去除首尾空白、转小写后，只有 `0`、`false`、`off` 表示停用；缺失、空值、`1` 和其他值表示启用。这样：

- 现有部署不写键也不会改变行为；
- 误写未知值不会导致生产上传意外停止；
- 需要停用时使用明确的 `0` / `false` / `off`。

替代方案：未知值失败关闭。否决，开关本身配置错误不应成为生产中断源；Redis 读取失败仍按失败关闭处理。

### 3. OBS 端在停止回调中检查插件总开关

`handle_stop.py` 在 `rec_stop_callback` 中：

1. 先更新 `obs:record=stop`；
2. 读取 `biliup:plugin-enabled`；
3. 停用或读取失败时记录日志并直接返回，不执行 RPUSH；
4. 启用时按原逻辑取最新录制文件并推入队列。

选择在停止回调内检查而不是在 `script_load` 时缓存，是为了让开关切换立即影响下一次录制停止。代价是每次停止多一次 Redis GET，可忽略。

OBS 端没有交互式错误通道，因此开关读取失败只写 OBS 日志并按停用处理，不抛出异常打断状态更新。

### 4. 开关逻辑集中在 `PerfectBili.Common`

新增：

- `Get-PluginSwitchState` / `Test-PluginEnabled`
- `Get-UploadSwitchState` / `Test-UploadEnabled`

`Get-UploadSwitchState` 同时读取两个键，返回插件状态、上传键原始值、上传键状态和最终 `Enabled`。`upload_switch.ps1` 用它展示层级，`upload_video.ps1` 用 `Test-UploadEnabled` 决定是否消费。这样 `false` / `off` 的解释只有一处，避免脚本之间漂移。

选择在 Common 中实现而不是每个脚本各自 GET，是因为已有 `Invoke-RedisCli` 的 UTF-8 和错误处理，复用它可以保持 Windows PowerShell 5.1 兼容。

### 5. 两个管理脚本，默认只读

- `plugin_switch.ps1`：`-Status`（默认）/ `-On` / `-Off`，写 `biliup:plugin-enabled`。
- `upload_switch.ps1`：`-Status`（默认）/ `-On` / `-Off`，写 `biliup:upload-enabled`；状态输出同时显示插件总开关和最终有效状态。
- 两者都默认读 `win_scripts/render.config.psd1`，允许 `-RedisHost`、`-RedisPort`、`-RedisDatabase`、`-RedisCliPath` 覆盖。
- 两者都支持 `-DryRun`，只显示将写入的值，便于在不改生产 Redis 的情况下验证配置。

`upload_switch.ps1 -On` 在插件总开关关闭时仍写入 `1`，但输出“有效上传仍停用”的提示。这样不覆盖用户对上传开关的独立设置，插件恢复后自动回到用户期望的上传状态。

### 6. 上传端改为 5 秒超时轮询

`upload_video.ps1` 是历史上传端，本次作为仓库内参考实现：

- 每轮先检查有效上传状态；
- 停用时记录一次状态并 `Start-Sleep`，不执行 BLPOP；
- 启用时使用 `BLPOP ... 5`，避免无限阻塞导致开关关闭后仍取走任务；
- 已取出的任务允许完成，符合“切换在下一个任务前生效”。

生产 Node-RED 需要在时间窗口按同一契约改造；本次只写文档。

### 7. 不把开关检查放进 render_video.ps1

渲染不属于上传，上传开关停用时仍应允许渲染和入队。因此 `render_video.ps1` 不读取开关。插件总开关也只控制 OBS 自动入队，不影响渲染 worker。

## Risks / Trade-offs

- **Node-RED 未更新前上传开关不生效** → 文档显著标注；仓库侧先部署只影响 `upload_video.ps1`，生产 Node-RED 仍会消费并上传队列。插件总开关能立即阻止 OBS 新增任务，但已入队任务仍会被旧 flow 上传。
- **插件总开关关闭会连带停上传，可能与只停入队的预期不同** → 状态脚本明确显示“有效上传”，文档说明层级；需要只停入队时，运维需理解该联动。
- **上传端轮询带来最多 5 秒延迟** → 可接受；当前任务允许完成，避免半途中断上传。
- **开关读取失败导致暂停** → 有意的失败关闭；日志会持续提示，Redis 恢复后自动继续。
- **未知开关值按启用处理** → 文档明确只有 `0` / `false` / `off` 停用；避免误写导致意外停机。
- **OBS 脚本部署目录与仓库不同步** → 部署时必须复制 `handle_stop.py`，否则线上 OBS 不会检查插件总开关。
- **编码风险** → PowerShell 文件保持 UTF-8 with BOM + LF，Python/Markdown 保持 UTF-8 无 BOM + LF。

## Migration Plan

1. 部署 `PerfectBili.Common`、两个开关脚本和更新后的 `handle_stop.py` 到对应机器/OBS 目录。两个 Redis 键都不存在时，所有行为与现在一致。
2. 在测试 Redis 上验证 `plugin_switch.ps1 -Status/-On/-Off`、`upload_switch.ps1 -Status/-On/-Off` 和 `upload_video.ps1 -ValidateOnly`；不要用生产队列做消费测试。
3. 需要暂停 OBS 自动入队时，执行 `plugin_switch.ps1 -Off`；OBS 仍录制，已入队任务按上传开关处理。
4. 需要暂停上传时，执行 `upload_switch.ps1 -Off`；仓库内 `upload_video.ps1` 立即停止消费。
5. 等 Node-RED 时间窗口，更新 `biliup 直接 v2` flow：每次 BLPOP 前读取两个键，按“插件 AND 上传”判断有效状态，停用时不取任务。先用测试队列验证，再切生产。
6. 生产验证：开关缺失时行为不变；`-Off` 后队列只累积；`-On` 后恢复；插件关闭时上传也停止。
7. 回滚：把两个键设为 `1` 或删除；必要时回退 Node-RED flow。仓库侧脚本向后兼容，可保留。

## Open Questions

- Node-RED 用何种配置/节点实现开关读取，在时间窗口实施时决定，不影响本次仓库侧代码。
- profile 账号标识的后续变更已单独保留，待本期开关验收后再排期。
