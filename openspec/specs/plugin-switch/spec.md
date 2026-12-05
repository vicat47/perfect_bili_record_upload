# plugin-switch Specification

## Purpose

用一个 Redis 开关控制 OBS 插件是否在录制停止时自动入队，让暂停自动任务时不必卸载 OBS 脚本，同时保持录制、手动入队和渲染流程可用。

## Requirements

### Requirement: 插件总开关的取值语义

插件总开关使用 Redis 键 `biliup:plugin-enabled`。键缺失、空值、`1` 或其他非停用值 SHALL 表示启用；`0`、`false`、`off`（不区分大小写，忽略首尾空白）SHALL 表示停用。开关默认启用，以兼容现有未写入该键的部署。

#### Scenario: 键缺失时启用

- **WHEN** Redis 中不存在 `biliup:plugin-enabled`
- **THEN** OBS 插件认为自动入队已启用

#### Scenario: 值为 1 时启用

- **WHEN** `biliup:plugin-enabled` 的值为 `1`
- **THEN** OBS 插件认为自动入队已启用

#### Scenario: 值为 0 时停用

- **WHEN** `biliup:plugin-enabled` 的值为 `0`
- **THEN** OBS 插件认为自动入队已停用

#### Scenario: 兼容 false 和 off

- **WHEN** `biliup:plugin-enabled` 的值为 `false`、`FALSE`、`off` 或带空白的 ` off `
- **THEN** OBS 插件认为自动入队已停用

### Requirement: 启用时保持原有自动入队行为

插件总开关启用时，OBS 录制停止回调 SHALL 继续设置 `obs:record=stop`，并把最新录制文件的 `filename` 和 `bvid` RPUSH 到 `biliup:render-list`，行为与改动前一致。

#### Scenario: 启用状态下停止录制

- **WHEN** `biliup:plugin-enabled` 缺失或为 `1`，且 OBS 停止录制
- **THEN** `obs:record` 被设为 `stop`，最新录制文件被推入 `biliup:render-list`

### Requirement: 停用时跳过自动入队

插件总开关停用时，OBS 录制停止回调 SHALL 继续设置 `obs:record=stop`，但 MUST NOT 向 `biliup:render-list` 写入任务。脚本 SHALL 在 OBS 日志中说明因开关停用而跳过入队。

#### Scenario: 停用状态下停止录制

- **WHEN** `biliup:plugin-enabled` 为 `0`，且 OBS 停止录制
- **THEN** `obs:record` 仍被设为 `stop`，但 `biliup:render-list` 不新增任务，OBS 日志有跳过说明

### Requirement: 开关读取失败时失败关闭

OBS 读取插件总开关失败时 MUST 按停用处理，不自动入队，并记录错误。读取失败 SHALL NOT 阻止 `obs:record=stop` 的状态更新。

#### Scenario: Redis 读取开关失败

- **WHEN** OBS 在录制停止回调中读取 `biliup:plugin-enabled` 时发生 Redis 错误
- **THEN** 脚本记录错误、仍更新 `obs:record`，且不尝试向队列写入任务

### Requirement: 插件总开关只控制 OBS 自动入队

插件总开关 SHALL 只影响 OBS 录制停止时的自动入队。手动执行 `enqueue_render.ps1`、`Add-UploadQueue` 以及渲染 worker SHALL 不受该开关影响。

#### Scenario: 停用后仍可手动入队和渲染

- **WHEN** `biliup:plugin-enabled` 为 `0`
- **THEN** 手动入队仍然成功，渲染 worker 仍可处理已有任务

### Requirement: 插件开关管理脚本

仓库 SHALL 提供 `win_scripts/plugin_switch.ps1`。脚本默认执行 `-Status` 查询并输出中文状态；`-On` MUST 将 `biliup:plugin-enabled` 写为 `1`；`-Off` MUST 写为 `0`。Redis 配置默认读取 `render.config.psd1`，并允许通过参数覆盖 host、port、database 和 redis-cli 路径。

#### Scenario: 默认查询插件开关

- **WHEN** 不带参数执行 `plugin_switch.ps1`
- **THEN** 脚本只读取并显示插件开关状态，不修改 Redis

#### Scenario: 关闭插件自动入队

- **WHEN** 执行 `plugin_switch.ps1 -Off`
- **THEN** `biliup:plugin-enabled` 被设置为 `0`，并提示 OBS 将不再自动入队

#### Scenario: 开启插件自动入队

- **WHEN** 执行 `plugin_switch.ps1 -On`
- **THEN** `biliup:plugin-enabled` 被设置为 `1`，并提示 OBS 恢复自动入队

#### Scenario: 覆盖 Redis 连接参数

- **WHEN** 执行 `plugin_switch.ps1 -Status -RedisHost 127.0.0.1 -RedisPort 6380 -RedisDatabase 2`
- **THEN** 脚本使用指定连接参数查询，而不是配置文件中的值
