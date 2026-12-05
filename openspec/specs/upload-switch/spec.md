# upload-switch Specification

## Purpose

提供一个分层上传总开关，让运维可以在保留 OBS 录制、手动入队和视频渲染的前提下暂停自动上传，并明确插件总开关与上传开关的优先级。

## Requirements

### Requirement: 上传总开关的取值语义

上传总开关使用 Redis 键 `biliup:upload-enabled`。键缺失、空值、`1` 或其他非停用值 SHALL 表示启用；`0`、`false`、`off`（不区分大小写，忽略首尾空白）SHALL 表示停用。开关默认启用，以兼容现有未写入该键的部署。

#### Scenario: 键缺失时启用

- **WHEN** Redis 中不存在 `biliup:upload-enabled`，且插件总开关启用
- **THEN** 上传端认为上传已启用

#### Scenario: 值为 1 时启用

- **WHEN** `biliup:upload-enabled` 的值为 `1`，且插件总开关启用
- **THEN** 上传端认为上传已启用

#### Scenario: 值为 0 时停用

- **WHEN** `biliup:upload-enabled` 的值为 `0`
- **THEN** 上传端认为上传已停用

#### Scenario: 兼容 false 和 off

- **WHEN** `biliup:upload-enabled` 的值为 `false`、`FALSE`、`off` 或带空白的 ` off `
- **THEN** 上传端认为上传已停用

### Requirement: 插件总开关优先于上传开关

上传端 SHALL 同时读取 `biliup:plugin-enabled` 和 `biliup:upload-enabled`。只有两个开关都启用时，上传才 SHALL 启用；插件总开关停用时 MUST 视为上传停用，无论上传开关的值是什么。

#### Scenario: 两个开关都启用

- **WHEN** `biliup:plugin-enabled` 和 `biliup:upload-enabled` 都缺失或为 `1`
- **THEN** 上传端允许消费任务并上传

#### Scenario: 仅上传开关停用

- **WHEN** `biliup:plugin-enabled` 启用，`biliup:upload-enabled` 为 `0`
- **THEN** 上传端不消费任务

#### Scenario: 插件开关停用但上传开关为 1

- **WHEN** `biliup:plugin-enabled` 为 `0`，`biliup:upload-enabled` 为 `1`
- **THEN** 上传端仍视为上传停用，不消费任务

### Requirement: 停用时上传端不消费任务

上传端 SHALL 在每次 `BLPOP` 前检查有效上传状态，并使用带超时的轮询，使开关变化能在下一次轮询生效。有效状态为停用时上传端 MUST NOT 消费队列任务，只记录状态并等待重试；任务执行期间开关被关闭时，当前任务 MAY 完成，后续任务不得再被取出。

#### Scenario: 启动时开关已关闭

- **WHEN** 上传端启动时有效上传状态为停用
- **THEN** 上传端不执行 `BLPOP`，不消费任何任务，并周期性重试检查

#### Scenario: 空闲时关闭开关

- **WHEN** 上传端处于轮询等待状态，有效上传状态变为停用
- **THEN** 下一次轮询不再取任务，队列中的任务保持未消费

#### Scenario: 任务执行中关闭开关

- **WHEN** 上传端正在执行一个上传任务时有效上传状态变为停用
- **THEN** 当前任务允许完成，后续任务不再被取出

#### Scenario: 重新启用后恢复消费

- **WHEN** 有效上传状态恢复为启用
- **THEN** 上传端在下一次轮询恢复消费队列任务

#### Scenario: 开关读取失败时失败关闭

- **WHEN** 上传端读取开关时 Redis 出错
- **THEN** 上传端记录错误并重试，且在状态未知期间不消费任务

### Requirement: 上传开关不影响录制、入队和渲染

上传总开关只控制自动上传。开关停用时，OBS 录制停止、手动入队和 `render_video.ps1` SHALL 继续正常工作，任务 MAY 在队列中累积。插件总开关单独控制 OBS 是否自动入队。

#### Scenario: 停用后仍可手动入队和渲染

- **WHEN** 有效上传状态为停用
- **THEN** 手动入队仍然成功，渲染 worker 仍可处理任务，仅上传被暂停

### Requirement: 上传开关管理脚本

仓库 SHALL 提供 `win_scripts/upload_switch.ps1`。脚本默认执行 `-Status` 查询并输出中文状态；`-On` MUST 将 `biliup:upload-enabled` 写为 `1`；`-Off` MUST 写为 `0`。状态输出 SHALL 同时显示插件总开关、上传开关和最终有效状态。Redis 配置默认读取 `render.config.psd1`，并允许通过参数覆盖 host、port、database 和 redis-cli 路径。

#### Scenario: 默认查询上传状态

- **WHEN** 不带参数执行 `upload_switch.ps1`
- **THEN** 脚本只读取并显示插件开关、上传开关和有效上传状态，不修改 Redis

#### Scenario: 关闭上传

- **WHEN** 执行 `upload_switch.ps1 -Off`
- **THEN** `biliup:upload-enabled` 被设置为 `0`，并输出上传已停用的中文提示

#### Scenario: 开启上传

- **WHEN** 执行 `upload_switch.ps1 -On`
- **THEN** `biliup:upload-enabled` 被设置为 `1`，并输出上传已启用的中文提示

#### Scenario: 插件总开关关闭时开启上传

- **WHEN** `biliup:plugin-enabled` 为 `0` 时执行 `upload_switch.ps1 -On`
- **THEN** `biliup:upload-enabled` 被写为 `1`，但脚本提示有效上传仍因插件总开关关闭而停用
