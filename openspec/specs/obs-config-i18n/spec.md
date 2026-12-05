# obs-config-i18n Specification

## Purpose

OBS 脚本配置页面根据 OBS 当前界面语言显示中文或英文标签，并翻译上传账号下拉框中的动态文案，同时保持配置项、队列和 BVID/profile 绑定行为不变。

## Requirements

### Requirement: 配置页自动跟随 OBS 语言

OBS 脚本 SHALL 读取 OBS 当前 locale，并以 `zh-*` 显示简体中文、其他 locale 显示英文；脚本 MUST NOT 增加手动语言选择属性，读取 locale 失败时 MUST 回退英文。

#### Scenario: OBS 使用中文

- **WHEN** OBS 当前 locale 是 `zh-CN`
- **THEN** 配置页显示中文标签，例如 `要上传的 BVID`、`上传账号`

#### Scenario: OBS 使用英文

- **WHEN** OBS 当前 locale 是 `en-US`
- **THEN** 配置页显示英文标签，例如 `BVID to upload`、`Upload profile`

#### Scenario: 未知或读取失败

- **WHEN** OBS locale 是不支持的值，或读取 locale 抛出异常
- **THEN** 配置页显示英文标签，不中断脚本加载

### Requirement: 配置项标签本地化

配置页的静态标签 SHALL 按当前语言显示：BVID 输入、自动入队开关、上传账号下拉框、重新加载配置按钮，以及 Redis host/port/database；配置项的 name 和已保存设置 MUST 保持不变。

#### Scenario: 中文属性标签

- **WHEN** 当前语言为中文
- **THEN** 静态标签分别为 `要上传的 BVID`、`自动入队录制`、`上传账号`、`从配置重新加载账号`、`Redis 主机`、`Redis 端口`、`Redis 数据库`

#### Scenario: 英文属性标签

- **WHEN** 当前语言为英文
- **THEN** 静态标签分别为 `BVID to upload`、`Auto enqueue recordings`、`Upload profile`、`Reload profiles from config`、`Redis host`、`Redis port`、`Redis database`

### Requirement: 动态下拉项本地化

上传账号下拉框中的默认账号提示、带名称的默认账号提示和“不在配置中”提示 SHALL 随当前语言翻译；下拉框保存的值 MUST 仍然是 UID 或空字符串。

#### Scenario: 中文默认账号提示

- **WHEN** 当前语言为中文，且全局配置存在默认账号
- **THEN** 第一项显示 `（上传端默认账号：<name>）` 或 `（上传端默认账号）`

#### Scenario: 中文未配置账号提示

- **WHEN** 当前语言为中文，且当前选择不在 `profiles.json` 中
- **THEN** 该项显示 `<uid>（不在配置中）`

#### Scenario: 英文动态提示

- **WHEN** 当前语言为英文
- **THEN** 下拉框显示 `(uploader default)`、`(uploader default: <name>)` 或 `<uid> (not in config)`

### Requirement: 非 UI 行为保持不变

i18n 只影响配置页显示；队列 JSON、Redis 键、BVID/profile 绑定、cookie 解析和脚本日志内容 MUST 保持现有行为。

#### Scenario: 队列 JSON 不因语言改变

- **WHEN** 当前语言为中文或英文，且录制停止触发入队
- **THEN** 写入 `biliup:render-list` 的 JSON 仍只包含 `filename`、`bvid` 和可选的 `profile`
