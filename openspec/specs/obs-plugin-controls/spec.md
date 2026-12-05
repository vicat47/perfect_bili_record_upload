# obs-plugin-controls Specification

## Purpose

让 OBS 从录制产出目录的共享配置读取 profile 名单和 B 站显示名，替代手动名单，并继续把选择的 UID 写入队列，同时保留本地自动入队开关和 Redis 全局开关的约束。

## Requirements

### Requirement: OBS 读取共享 profile 配置

OBS SHALL 从录制产出目录下的 `.biliup/profiles.json` 读取 profile 配置。当前 Windows 路径为 `X:\record\OBS\source\.biliup\profiles.json`，NAS 对应 `/mnt/record/OBS/source/.biliup/profiles.json`。文件 MUST 为 JSON 对象，包含可选的 `defaultProfile` 和 `profiles` 数组；每个 profile 项 MUST 包含 `uid`，可选 `name`。

#### Scenario: 读取有效配置

- **WHEN** `profiles.json` 存在且包含 `defaultProfile` 和合法的 `profiles` 数组
- **THEN** OBS 加载其中的默认 UID、UID 列表和显示名

#### Scenario: UID 格式校验

- **WHEN** `profiles.json` 中的 `uid` 不匹配 `^[a-z0-9][a-z0-9._-]{0,63}$`
- **THEN** 该项被忽略，OBS 日志记录原因，不影响其他 profile

#### Scenario: 重复 UID

- **WHEN** `profiles.json` 中出现重复 UID
- **THEN** 只保留第一次出现的项，后续重复项被忽略并记录日志

#### Scenario: 默认 UID 不在列表

- **WHEN** `defaultProfile` 非空但不在 `profiles` 的 UID 列表中
- **THEN** OBS 把默认 UID 视为未设置并记录日志，不阻断其他 profile

#### Scenario: 配置缺失或损坏

- **WHEN** `profiles.json` 不存在、不是合法 JSON 或不是 JSON 对象
- **THEN** OBS 记录日志，使用空配置继续运行，不中断录制或脚本加载

### Requirement: OBS 下拉框显示用户名

OBS SHALL 用全局配置生成 `upload_profile` 下拉框，包含 `(uploader default)` 和每个 profile 的显示项。显示项 SHOULD 使用 `显示名 (UID)`；没有显示名时使用 UID。下拉框的值 MUST 是 UID 字符串，`(uploader default)` 的值 MUST 为空字符串。

#### Scenario: 显示用户名

- **WHEN** 配置包含 `{"uid":"123456789","name":"主账号"}`
- **THEN** 下拉框显示 `主账号 (123456789)`，选中后队列写入 `"profile":"123456789"`

#### Scenario: 没有显示名

- **WHEN** profile 项只有 UID、没有 `name`
- **THEN** 下拉框显示 UID 本身

#### Scenario: 当前选择已从配置移除

- **WHEN** 用户已选择 UID `123456789`，但重新加载配置后该 UID 不再存在
- **THEN** 下拉框保留 `123456789 (not in config)` 作为当前项，不自动切换到其他账号

#### Scenario: 空配置

- **WHEN** 配置为空或读取失败
- **THEN** 下拉框只包含 `(uploader default)`，OBS 仍可正常录制和停止

### Requirement: OBS 手动刷新 profile 配置

OBS SHALL 在脚本加载时读取一次 `profiles.json`，并提供“Reload profiles from config”按钮重新读取。重新读取 SHALL NOT 修改当前选择的 UID；如果当前 UID 已不在配置中，按“当前选择已从配置移除”处理。

#### Scenario: 手动修改配置后刷新

- **WHEN** 用户编辑 `profiles.json` 后点击“Reload profiles from config”
- **THEN** 下拉框使用新配置重新生成，当前 UID 保持不变或被标记为不在配置中

### Requirement: OBS 本地自动入队开关

OBS 属性面板 SHALL 提供布尔属性 `plugin_enabled`，默认启用。自动入队 SHALL 同时要求本地开关和 Redis `biliup:plugin-enabled` 都启用；任一侧停用或 Redis 读取失败时，脚本 MUST 更新 `obs:record=stop` 但跳过 `biliup:render-list` 入队，并在 OBS 日志说明原因。

#### Scenario: 本地和 Redis 都启用

- **WHEN** `plugin_enabled` 为真，且 Redis `biliup:plugin-enabled` 缺失或为 `1`
- **THEN** OBS 停止录制后更新 `obs:record=stop`，并把最新录制文件推入 `biliup:render-list`

#### Scenario: 本地开关关闭

- **WHEN** `plugin_enabled` 为假，且 OBS 停止录制
- **THEN** `obs:record` 仍被设为 `stop`，但队列不新增任务，OBS 日志说明本地开关已关闭

#### Scenario: Redis 插件开关关闭

- **WHEN** `plugin_enabled` 为真，但 Redis `biliup:plugin-enabled` 为 `0`
- **THEN** OBS 不向队列写入任务，OBS 日志说明全局开关已关闭

#### Scenario: Redis 开关读取失败

- **WHEN** `plugin_enabled` 为真，但读取 `biliup:plugin-enabled` 时发生 Redis 错误
- **THEN** 脚本记录错误、仍更新 `obs:record=stop`，且不尝试入队

### Requirement: OBS 入队 JSON 携带 profile

选择了非空 UID 时，OBS 录制停止后推入 `biliup:render-list` 的 JSON SHALL 包含 `profile` 字段，同时保留 `filename` 和 `bvid`；选择 `(uploader default)` 或 UID 为空时 MUST 省略 `profile`，JSON 与旧格式一致。

#### Scenario: 选择 profile 后入队

- **WHEN** 下拉框选择 `123456789`，且本地和 Redis 开关都启用，OBS 停止录制
- **THEN** 队列 JSON 为 `{"filename":"...","bvid":"BV...","profile":"123456789"}`

#### Scenario: 未选择 profile

- **WHEN** 下拉框选择 `(uploader default)`，且开关启用，OBS 停止录制
- **THEN** 队列 JSON 只包含 `filename` 和 `bvid`，不包含 `profile`

### Requirement: OBS 控件默认值和持久化

OBS 脚本 SHALL 为 `plugin_enabled` 默认 `true`，为 `upload_profile` 默认空字符串。控件值 SHALL 由 OBS 的脚本设置持久化，并在脚本重新加载后恢复。

#### Scenario: 首次加载使用默认值

- **WHEN** 脚本首次加载且没有保存过这些设置
- **THEN** 本地自动入队开关为开启，profile 选择为 `(uploader default)`

#### Scenario: 重新加载恢复设置

- **WHEN** 用户保存了本地开关和 profile 选择后重新加载脚本
- **THEN** 开关状态和 profile 选择恢复为用户上次保存的值
