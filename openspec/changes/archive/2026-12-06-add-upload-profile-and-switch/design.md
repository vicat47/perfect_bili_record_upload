# Design

## Context

当前生产链路是 OBS/脚本 `RPUSH` 到 `biliup:render-list`，由仓库外的 NAS Node-RED `biliup 直接 v2` flow `BLPOP` 后执行 `biliup append`。OBS 侧已经可以从 `X:\record\OBS\source\.biliup\profiles.json` 读取 profile 名单并写入 UID；本变更负责其余 PowerShell 入队入口、渲染透传和上传端账号映射。

`profiles.json` 由用户手动维护，不自动同步。上传端和 Node-RED 读取同一份文件，但各自在本机解析 cookie。

## Goals / Non-Goals

**Goals:**

- PowerShell 入队入口能写入并校验 UID。
- 上传端读取全局 `defaultProfile` 和白名单，按 UID 解析 `biliup-<UID>.json`。
- 未知/非法 profile 失败关闭。
- 渲染链路透传 profile。
- 用文档固定 Node-RED 后续契约。

**Non-Goals:**

- 不修改 OBS 属性面板；OBS 的全局配置读取已由 `add-obs-plugin-controls` 交付。
- 不自动生成或同步 `profiles.json`；用户手动维护。
- 不访问、不修改、不部署 Node-RED flow。
- 不把 `upload_video.ps1` 改成消费 `biliup:render-list`，也不替代生产 Node-RED。
- 不修改 `RenderVideo` 模块、`docker/uploader` legacy、旧 `biliup:upload-list` flow 定位。

## Decisions

### 1. `profile` 使用 B 站 UID

任务 JSON 以 `filename`、`bvid` 开头，仅在 profile 非空时追加 `"profile"`。profile 是 B 站 UID 字符串，统一使用 `^[a-z0-9][a-z0-9._-]{0,63}$`，空字符串和纯空白视为未提供。

选择 UID 而不是任意别名，是为了让 OBS 下拉框、全局配置、cookie 文件名和 Node-RED 配置使用同一个稳定标识。显示名只存在于 `profiles.json`，不进入队列。

### 2. 全局配置读取

上传端默认读取：

```text
Windows: X:\record\OBS\source\.biliup\profiles.json
NAS:     /mnt/record/OBS/source/.biliup/profiles.json
```

可用 `upload.config.psd1` 的 `ProfileConfigPath` 覆盖。配置格式：

```json
{
  "version": 1,
  "defaultProfile": "123456789",
  "profiles": [
    { "uid": "123456789", "name": "主账号" },
    { "uid": "987654321", "name": "副账号" }
  ]
}
```

- 配置存在且合法时，`profiles` 作为白名单，`defaultProfile` 作为无 profile 任务的默认账号。
- 配置缺失/损坏时记录警告，回退到本地 `Profiles` 显式映射和 `biliup-<UID>.json` 约定；无 profile 任务回退 biliup 默认 `cookies.json`。
- 只读，不写 cookie 内容或绝对路径到共享文件。

选择共享配置而不是在每个 PowerShell 配置里重复 profile 列表，是为了让 OBS、上传端和 Node-RED 共享默认账号和白名单，减少漂移。

### 3. 账号解析顺序与失败关闭

解析顺序：

1. 任务 `profile`；
2. 任务无 profile 时使用全局 `defaultProfile`；
3. 两者都没有时进入 legacy 模式：不传 `-u`，使用 biliup 默认 `cookies.json`。

确定 profile 后：

1. 查找本地 `Profiles.<UID>.CookieFile`；
2. 没有可用显式路径时使用 `Join-Path CookieDirectory "biliup-<UID>.json"`；
3. 相对路径相对于配置文件所在目录解析；
4. 文件不存在、profile 非法或不在全局白名单时任务失败，推入 `biliup:upload-failed` 并通知，绝不换账号。

`Profiles.<UID>.BiliupArgs` 可选；存在时覆盖全局 `BiliupArgs`。`-u` 由脚本统一放在 `append` 之前，配置中的参数不得再写 `-u`。

### 4. PowerShell 生产者

- `enqueue_render.ps1`：新增 `-Profile`，校验 UID 后写入 JSON；未传时不写 profile，交给全局默认。
- `Add-UploadQueue`：新增 `-Profile`，把 `profile` 加入保留字段，`-Metadata` 不能覆盖；空值省略。
- `render_video.ps1`：从任务读取 `profile`，写入 `biliup:processing:rendering`、上传任务和通知；无 profile 时不写空字段。
- `upload_video.ps1`：读取全局配置，解析 cookie，执行 `biliup -u`；失败时保留原始任务 JSON。

为了可测试，建议在 `PerfectBili.Common` 增加：

- `Test-UploadProfileName`：统一校验 UID；
- `Resolve-BiliupProfile`：读取全局配置和本地映射，返回 cookie 路径 / BiliupArgs / 是否 legacy，不执行上传。

### 5. Node-RED 只写契约，不实施

后续 Node-RED flow 需要：

- 从 `SOURCE_DIR/.biliup/profiles.json` 读取默认 UID 和白名单；
- 任务无 profile 时使用 `defaultProfile`；
- 任务有 profile 时按 UID 找 `/mnt/record/OBS/source/...` 之外的本地 cookie 目录，执行 `biliup -u <biliup-UID>.json append`；
- profile 不在白名单、cookie 缺失或非法时推入 `biliup:upload-failed`，不换账号；
- `biliup:processing:uploading`、失败列表和通知保留 profile。

flow 的实现语言、节点结构、cookie 在 NAS 上的具体目录不在本次决定范围。

### 6. 开关与 profile 的职责边界

- `biliup:plugin-enabled` 决定 OBS 是否自动入队；profile 不影响入队开关。
- `biliup:upload-enabled` 决定上传端是否消费任务；开关关闭时任务保留，profile 原样留在 JSON 中。
- 上传端恢复消费后才解析 profile；未知账号按失败关闭处理，不会因为开关恢复而换号。

## Risks / Trade-offs

- **手动维护的 `profiles.json` 与本地 cookie 不同步** → 白名单和 cookie 解析分别校验；缺失 cookie 失败关闭；文档说明新增账号要同时放 cookie 和配置。
- **全局配置缺失时回退本地映射，可能绕过白名单** → 只在配置缺失/损坏时回退；正常情况下白名单优先。
- **defaultProfile 改变旧任务账号** → 默认账号是用户自己的 UID；旧任务没有 profile 时按全局默认处理，文档要求部署前确认。
- **Windows/NAS 路径和大小写差异** → profile 强制小写 UID，cookie 统一 `biliup-<UID>.json`；路径由各机器本地配置。
- **Node-RED 未更新前 profile 不生效** → 交付说明显著标注；仓库侧先部署不会改变生产行为。
- **PowerShell 历史上传端不是生产上传端** → 用 `upload_video.ps1` 做参考实现和测试，生产行为等 Node-RED 时间窗口。

## Migration Plan

1. 在 `X:\record\OBS\source\.biliup\profiles.json` 配置自己的 UID、显示名和 `defaultProfile`。
2. 在 `CookieDirectory` 放置 `biliup-<UID>.json`，或为特殊账号配置 `Profiles.<UID>.CookieFile`。
3. 部署 PowerShell 脚本和配置示例；先用 `-ValidateOnly` / `-WhatIf` 验证，不写生产 Redis。
4. 用临时配置和假 biliup 验证 `-u` 参数顺序、默认账号和未知 profile 失败路径。
5. 等 Node-RED 时间窗口，更新 flow 读取同一份 `profiles.json` 并映射 cookie。
6. 生产验证：无 profile 任务走全局默认；带 UID 任务走目标账号；未知 UID 进入失败列表。
7. 回滚：移除 `defaultProfile` 或恢复旧 flow；仓库侧脚本向后兼容，未知 `profile` 字段不影响旧消费者。

## Open Questions

- 实际 UID、显示名和 `defaultProfile` 由用户在 `profiles.json` 中维护。
- Node-RED 的 cookie 目录和配置位置在时间窗口实施时决定。
