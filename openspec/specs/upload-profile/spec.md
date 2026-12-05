# upload-profile Specification

## Purpose

让队列任务携带 B 站 UID 形式的账号标识，让上传端按共享 `profiles.json` 的默认账号和白名单选择 biliup cookie，避免多账号场景串号；未知账号必须失败关闭，不能静默换号。

## Requirements

### Requirement: 队列任务支持可选 profile 字段

队列任务 JSON SHALL 支持可选的 `profile` 字符串字段，值为 B 站 UID，用于标识目标上传账号。`profile` 出现时 MUST 匹配 `^[a-z0-9][a-z0-9._-]{0,63}$`；空字符串或仅空白字符 MUST 视为未提供并从 JSON 中省略。缺少 `profile` 的旧任务 MUST 继续有效。

#### Scenario: 带 profile 的任务

- **WHEN** 入队入口收到有效 UID `123456789`
- **THEN** 队列 JSON 包含 `"profile":"123456789"`，并保留原有的 `filename` 和 `bvid` 字段

#### Scenario: 空 profile 被省略

- **WHEN** 入队入口收到空字符串或仅空白字符的 profile
- **THEN** 队列 JSON 不包含 `profile` 字段，与旧格式一致

#### Scenario: 非法 profile 被拒绝

- **WHEN** 入队入口收到包含空格、斜杠、大写字母或其他非法字符的 profile
- **THEN** 入队失败并给出明确错误，不写入 Redis 队列

#### Scenario: 旧任务保持兼容

- **WHEN** 上传端从队列取出只有 `filename` 和 `bvid` 的旧任务
- **THEN** 任务仍可正常解析，并按全局默认账号规则上传

### Requirement: 上传端读取全局 profile 配置

上传端 SHALL 从共享配置读取 `defaultProfile` 和 `profiles` 白名单。Windows 默认路径为 `X:\record\OBS\source\.biliup\profiles.json`，NAS 默认路径为 `/mnt/record/OBS/source/.biliup/profiles.json`，可通过上传配置的 `ProfileConfigPath` 覆盖。配置存在且合法时，任务 profile MUST 在白名单中；无 profile 时 SHALL 使用 `defaultProfile`。

#### Scenario: 使用全局默认账号

- **WHEN** 任务没有 profile，全局配置的 `defaultProfile` 为 `123456789`，且该 UID 在 `profiles` 中
- **THEN** 上传端按 `123456789` 解析 cookie

#### Scenario: profile 不在白名单

- **WHEN** 全局配置存在，任务 profile 为 `999999`，但 `profiles` 中没有该 UID
- **THEN** 任务失败并进入 `biliup:upload-failed`，不尝试其他账号

#### Scenario: 全局配置缺失

- **WHEN** `ProfileConfigPath` 指向的文件不存在或无法解析
- **THEN** 上传端记录警告，仍按本地 `Profiles` 显式映射和 `biliup-<profile>.json` 约定继续解析

### Requirement: PowerShell 入队入口支持写入 profile

`enqueue_render.ps1` 和 `Add-UploadQueue` SHALL 支持为任务写入 `profile`。`enqueue_render.ps1` 使用 `-Profile`；`Add-UploadQueue` 使用 `-Profile`。OBS 属性面板的 profile 选择由 `add-obs-plugin-controls` 单独交付，不在本变更重复。

#### Scenario: enqueue_render 参数写入 profile

- **WHEN** 执行 `enqueue_render.ps1 -Profile 123456789`
- **THEN** 每条入队 JSON 包含 `"profile":"123456789"`

#### Scenario: Add-UploadQueue 写入 profile

- **WHEN** 执行 `Add-UploadQueue -Bvid BV... -Profile 123456789`
- **THEN** 每条队列 JSON 包含 `"profile":"123456789"`

### Requirement: profile 是保留字段

`Add-UploadQueue` 的 `-Metadata` SHALL NOT 覆盖 `filename`、`bvid` 或 `profile`。任何覆盖保留字段的尝试 MUST 在连接 Redis 前报错。

#### Scenario: Metadata 尝试覆盖 profile

- **WHEN** 调用 `Add-UploadQueue -Profile 123456789 -Metadata @{ profile = '987654321' }`
- **THEN** 命令报错并且不写入任何队列项

### Requirement: 上传端按 profile 解析 biliup 账号

当任务带有 profile 时，上传端 SHALL 先查本地配置中的显式 `Profiles` 映射；映射没有可用 `CookieFile` 时，MUST 回退到 `<CookieDirectory>/biliup-<profile>.json`。解析成功后 MUST 使用 `biliup -u <cookie> append ...`，且 `-u` 位于子命令 `append` 之前。

#### Scenario: 显式映射优先

- **WHEN** 任务 profile 为 `123456789`，且 `Profiles.123456789.CookieFile` 指向可读的 cookie 文件
- **THEN** 上传命令使用该 cookie 文件，而不是约定目录中的同名文件

#### Scenario: 按约定目录回退

- **WHEN** 任务 profile 为 `123456789`，没有显式映射，但 `CookieDirectory` 下存在 `biliup-123456789.json`
- **THEN** 上传命令使用 `<CookieDirectory>/biliup-123456789.json`

#### Scenario: 相对路径解析

- **WHEN** `CookieFile` 或 `CookieDirectory` 是相对路径
- **THEN** 上传端相对于配置文件所在目录解析它

### Requirement: 默认 profile 与旧任务行为

任务没有 profile 时，上传端 SHALL 使用全局配置的 `defaultProfile`。全局配置缺失、没有 `defaultProfile` 或该 UID 无效时，上传端 MUST 保持旧行为，调用不带 `-u` 的 biliup 命令并使用 biliup 默认 `cookies.json`。

#### Scenario: 应用全局默认 profile

- **WHEN** 任务没有 profile，且全局配置的 `defaultProfile` 为 `123456789`
- **THEN** 上传端按 `123456789` 解析 cookie 并传入 `-u`

#### Scenario: 没有全局默认

- **WHEN** 任务没有 profile，且全局配置没有可用的 `defaultProfile`
- **THEN** 上传端调用 `biliup append ...`，不传 `-u`，行为与改动前一致

### Requirement: 未知账号失败关闭

解析不到 profile 对应的 cookie 文件、profile 非法、profile 不在全局白名单，或无法确定账号时，上传端 MUST 让任务失败、推入 `biliup:upload-failed` 并发送通知。上传端 SHALL NOT 回退到其他账号、其他 cookie 或 biliup 默认 cookie。

#### Scenario: 未知 profile 且无约定文件

- **WHEN** 任务 profile 为 `123456789`，既无显式映射，`CookieDirectory` 下也没有 `biliup-123456789.json`
- **THEN** 任务进入 `biliup:upload-failed`，且不会使用默认账号上传

#### Scenario: 显式映射的 cookie 丢失

- **WHEN** 任务 profile 为 `123456789`，显式映射存在但 `CookieFile` 指向的文件不存在
- **THEN** 任务失败并进入 `biliup:upload-failed`，不尝试其他账号

#### Scenario: 任务中的 profile 非法

- **WHEN** 上传端取出 `profile` 不匹配 `^[a-z0-9][a-z0-9._-]{0,63}$` 的任务
- **THEN** 任务失败并进入 `biliup:upload-failed`，不执行 biliup

### Requirement: profile 在渲染与上传状态中透传

`render_video.ps1` SHALL 从任务读取 `profile`，并原样写入渲染 processing 状态、上传任务和通知；任务没有 `profile` 时 MUST 保持原有行为。上传端的 processing 状态、失败列表和通知 SHALL 包含或保留 `profile`。

#### Scenario: 渲染任务带 profile

- **WHEN** 渲染任务 JSON 包含 `profile`
- **THEN** `biliup:processing:rendering`、推入上传队列的 JSON 和渲染通知都包含该 profile

#### Scenario: 渲染任务不带 profile

- **WHEN** 渲染任务 JSON 没有 `profile`
- **THEN** 渲染状态、上传任务和通知仍能正常生成，且不出现空的 profile 字段

#### Scenario: 上传失败保留 profile

- **WHEN** 带 profile 的上传任务失败
- **THEN** `biliup:upload-failed` 中保留原始任务 JSON，包括 `profile`
