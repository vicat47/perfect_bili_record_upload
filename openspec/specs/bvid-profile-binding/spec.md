# bvid-profile-binding Specification

## Purpose

强制 BVID 与其所属 B 站账号的 profile 一致：已知绑定直接使用映射，未绑定 BVID 通过 view API 查询 owner，映射或校验失败时失败关闭，避免用错账号上传。

## Requirements

### Requirement: profiles.json 支持 bvidProfiles 映射

`profiles.json` MAY 包含可选的 `bvidProfiles` 对象，键为 BVID，值为 UID。BVID MUST 匹配 `^BV[0-9A-Za-z]+$`；UID MUST 存在于同一文件的 `profiles` 列表中。非法 BVID、未知 UID 或重复键 MUST 被忽略并记录日志。

#### Scenario: 有效绑定

- **WHEN** `bvidProfiles` 包含 `"BV1abc": "3465585"`，且 `3465585` 在 `profiles` 中
- **THEN** 系统把该 BVID 绑定到 UID `3465585`

#### Scenario: 非法 BVID

- **WHEN** `bvidProfiles` 的键不匹配 BVID 规则
- **THEN** 该绑定被忽略并记录日志，不影响其他绑定

#### Scenario: 绑定到未知 UID

- **WHEN** `bvidProfiles` 的值不在 `profiles` 列表中
- **THEN** 该绑定被忽略并记录日志，不产生不存在的 profile

#### Scenario: 没有映射

- **WHEN** `profiles.json` 没有 `bvidProfiles` 或映射为空
- **THEN** 所有 BVID 都按“未绑定”处理，上传端使用 view API 校验

### Requirement: OBS 按 BVID 自动选择 profile

OBS SHALL 在 BVID 有绑定时，把 `upload_profile` 设置为绑定 UID，并更新脚本设置。用户尝试选择其他 profile 时，OBS MUST 将其纠正回绑定 UID；停止录制时如果仍然不匹配，MUST 跳过入队并在 OBS 日志记录 BVID、绑定 UID 和当前 UID。

#### Scenario: 输入已绑定 BVID

- **WHEN** 用户在 OBS 输入 `BV1abc`，且 `bvidProfiles` 把它绑定到 `3465585`
- **THEN** `Upload profile` 自动切换到 `3465585`

#### Scenario: 手选不匹配 profile

- **WHEN** BVID 绑定到 `3465585`，用户在下拉框选择 `6499366`
- **THEN** OBS 把选择纠正回 `3465585` 并记录日志

#### Scenario: 停止时仍不匹配

- **WHEN** 停止录制时 BVID 绑定到 `3465585`，但当前 profile 不是 `3465585`
- **THEN** OBS 更新 `obs:record=stop`，但不向 `biliup:render-list` 入队，并记录错误

#### Scenario: 未绑定 BVID

- **WHEN** 输入 `BV1xyz`，且 `bvidProfiles` 没有该 BVID
- **THEN** OBS 保留当前 profile 选择并允许入队，由上传端调用 view API 校验

### Requirement: 上传端优先使用 BVID 绑定

上传端解析任务时 SHALL 先检查 `bvidProfiles`。如果 BVID 有绑定，effective profile MUST 等于绑定 UID；任务没有 profile 时 SHALL 使用绑定 UID；任务 profile 与绑定不一致时 MUST 失败关闭，不调用 biliup。

#### Scenario: 使用绑定 UID

- **WHEN** BVID 绑定到 `3465585`，任务没有 `profile`
- **THEN** 上传端使用 `3465585` 的 cookie

#### Scenario: 任务 profile 与绑定不一致

- **WHEN** BVID 绑定到 `3465585`，任务 `profile` 为 `6499366`
- **THEN** 任务进入 `biliup:upload-failed`，不调用 biliup

### Requirement: 未绑定 BVID 使用 view API 校验 owner

BVID 没有绑定时，上传端 SHALL 使用任务 profile 或全局 `defaultProfile` 作为 effective profile，并调用 B 站 `https://api.bilibili.com/x/web-interface/view?bvid=<BVID>` 查询 `data.owner.mid`。owner 与 effective profile 不一致、接口失败、返回错误或没有 owner 时 MUST 失败关闭。没有 effective profile 时 MUST 失败关闭，不能静默使用 biliup 默认 cookie。

#### Scenario: API 校验通过

- **WHEN** BVID 未绑定，任务 profile 为 `3465585`，view API 返回 `owner.mid=3465585`
- **THEN** 上传端继续解析 cookie 并上传

#### Scenario: API 返回其他账号

- **WHEN** BVID 未绑定，任务 profile 为 `3465585`，view API 返回 `owner.mid=6499366`
- **THEN** 任务进入 `biliup:upload-failed`，不调用 biliup

#### Scenario: API 查询失败

- **WHEN** view API 超时、网络错误、返回非 0 或没有 `data.owner.mid`
- **THEN** 任务进入 `biliup:upload-failed`，不调用 biliup

#### Scenario: 没有 effective profile

- **WHEN** 任务没有 profile，全局配置没有可用 `defaultProfile`，且 BVID 未绑定
- **THEN** 任务失败关闭，不能使用无法校验的默认 cookie

### Requirement: BVID 与 profile 在状态中保留

上传端的 `biliup:processing:uploading`、失败列表和通知 SHALL 保留 `bvid` 和 effective `profile`；失败列表 MUST 保存原始任务 JSON，不能因为绑定校验失败丢掉字段。

#### Scenario: 绑定校验失败保留原任务

- **WHEN** 任务因 BVID/profile 不匹配或 API 校验失败而失败
- **THEN** `biliup:upload-failed` 中保留原始 `bvid`、`profile` 和其他字段
