# Design

## Context

`profile` 是 B 站 UID，`bvid` 是目标稿件。B 站上一个 BVID 只属于一个账号，因此 `bvid` 和 `profile` 必须匹配。当前队列和 OBS 只保证两个字段一起传递，没有校验归属；选错 profile 时只能等 `biliup append` 失败。

OBS 已经读取 `.biliup/profiles.json` 并显示用户名；上传端已经能按 UID 找 `biliup-<UID>.json`。本变更在这两个基础上增加绑定映射和 API 兜底。

## Goals / Non-Goals

**Goals:**

- `profiles.json` 可声明 BVID 到 UID 的显式绑定。
- OBS 输入 BVID 后自动切换到绑定 profile，并阻止不匹配的入队。
- 上传端优先使用映射；未绑定 BVID 用 view API 校验 owner。
- 校验失败时失败关闭，保留原始任务。

**Non-Goals:**

- 不自动创建 BVID 或修改 B 站稿件。
- 不修改 Node-RED flow 本体，只更新对接文档。
- 不改变账号 cookie 的存放位置（`.biliup/auth`）。
- 不实现 BVID 列表的远程同步；映射由用户手动维护。

## Decisions

### 1. `bvidProfiles` 映射格式

在 `profiles.json` 增加可选对象：

```json
{
  "version": 1,
  "defaultProfile": "3465585",
  "profiles": [
    { "uid": "3465585", "name": "vicat_47" },
    { "uid": "6499366", "name": "四野八重樱" }
  ],
  "bvidProfiles": {
    "BV1xxxxxxxxx": "3465585",
    "BV1yyyyyyyyy": "6499366"
  }
}
```

校验：

- BVID 必须匹配 `^BV[0-9A-Za-z]+$`，区分大小写。
- UID 必须在 `profiles` 中存在。
- 非法 BVID、未知 UID、重复键忽略并记录警告。
- 没有该字段时视为没有显式绑定，全部走 API 校验。

选择显式映射而不是只靠 API，是因为 OBS 在入队前需要立即知道 BVID 属于哪个账号，且 API 对未公开/审核中的视频不一定可靠。

### 2. OBS 自动选择和阻止不匹配

`load_profile_config` 同时加载 `bvidProfiles`。OBS 在以下时机应用绑定：

- `script_load` / `script_update` 读取完 BVID 和 profile 后；
- 用户修改 BVID 的 modified callback；
- 用户修改 profile 下拉框时。

规则：

- BVID 有绑定：把 `upload_profile` 设置为绑定 UID，并写回 OBS settings。
- 用户手选其他 UID：纠正回绑定 UID，并写 OBS 日志。
- 停止录制时再校验一次：如果仍不匹配，更新 `obs:record=stop` 但不入队，记录 BVID、绑定 UID、当前 UID。
- BVID 未绑定：保留用户当前选择；入队后由上传端 API 校验。
- BVID 为空：不应用绑定。

这样 OBS 端能尽早阻止明显错误的组合，API 只作为未绑定 BVID 的兜底。

### 3. 上传端解析顺序

`Resolve-BiliupProfile` 增加 `Bvid` 参数，解析顺序变为：

1. 检查 `bvidProfiles`：
   - 有绑定：effective profile 必须是绑定 UID；任务 profile 为空时使用绑定 UID；任务 profile 不一致时抛错。
   - 无绑定：任务 profile -> 全局 `defaultProfile`。
2. 没有 effective profile：抛错，不能使用无法校验的默认 cookie。
3. 按本地 `Profiles.<UID>.CookieFile` 或 `<CookieDirectory>/biliup-<UID>.json` 解析 cookie。
4. 调用方（`upload_video.ps1` / Node-RED）对未绑定 BVID 调用 view API。

显式映射优先于 API，减少网络请求和抖动；API 只处理新增/未登记的 BVID。

### 4. view API 校验

未绑定 BVID 使用：

```text
GET https://api.bilibili.com/x/web-interface/view?bvid=<BVID>
```

检查：

- HTTP 成功；
- `code == 0`；
- `data.owner.mid` 存在；
- `owner.mid` 与 effective profile 相等。

请求可带上 effective profile 的 cookie，以提高未公开/审核中稿件的可读性；不带 cookie 时只依赖公开接口。无论哪种方式，查询失败、没有 owner 或 owner 不一致都失败关闭。

`upload_video.ps1` 在 `Resolve-BiliupProfile` 成功后、设置 processing 状态前执行 API 校验；失败时推入 `biliup:upload-failed`，不调用 biliup。PowerShell 5.1 需要显式启用 TLS 1.2。

### 5. 失败关闭与状态保留

- 映射不一致、API 不一致、API 失败、没有 effective profile：都进入 `biliup:upload-failed`。
- 失败列表保留原始任务 JSON（包含 `bvid` 和 `profile`）。
- processing 状态使用 effective profile；通知写 effective profile 和失败原因。
- 日志只记录 BVID、UID、cookie 路径，不记录 cookie 内容。

### 6. Node-RED 契约

Node-RED 后续需要：

- 读取同一个 `profiles.json` 的 `profiles`、`defaultProfile`、`bvidProfiles`；
- 映射优先，未绑定 BVID 调 view API；
- owner 不匹配或 API 失败时推 `biliup:upload-failed`；
- processing、失败列表和通知保留 BVID/profile。

本变更只更新文档，不修改 flow。

## Risks / Trade-offs

- **手动映射可能遗漏新 BVID** → 未绑定走 API 兜底；API 失败按用户要求失败关闭，任务进入失败列表。
- **view API 对未公开/审核中稿件可能不可用** → 可带 profile cookie；仍失败则人工处理，不猜测账号。
- **API 限流/网络抖动** → 未绑定任务才会请求；失败不自动重试，避免坏任务循环。
- **OBS 自动切换可能覆盖用户选择** → 绑定 BVID 的账号是唯一合法账号，覆盖是预期行为；日志说明。
- **旧任务没有 profile** → 为满足绑定校验，没有 effective profile 时失败关闭；部署前必须配置全局 `defaultProfile`。
- **Node-RED 未更新** → 生产 flow 仍不校验绑定；profile 只作为字段传递，需等时间窗口。

## Migration Plan

1. 在 `profiles.json` 增加 `bvidProfiles`，先登记现有目标 BVID。
2. 部署 OBS 脚本（读取新字段、自动选择）并重载。
3. 更新 `upload_video.ps1` / Common，测试映射命中、未绑定 API 成功、owner 不一致、API 失败。
4. 在 Node-RED 时间窗口实现同样的映射/API 逻辑。
5. 回滚：移除 `bvidProfiles` 可恢复为“全部 API 校验”；回退 flow 即可恢复旧行为。

## Open Questions

- 现有目标 BVID 列表由用户提供；当前可以先留空，未绑定 BVID 会走 API。
- Node-RED 的 cookie/API 实现细节在时间窗口决定。
