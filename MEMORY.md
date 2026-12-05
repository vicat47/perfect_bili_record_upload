# MEMORY

本文件记录 `perfect_bili_record_upload` 的部署环境、长期约定和排障线索。这里只记录角色、路径和约定，不记录 cookie 内容、密码、token 等秘密。

## 1. 机器与职责

| 角色 | 说明 |
| --- | --- |
| Windows 开发/仓库机 | 仓库：`D:\Documents\Code\other\perfect_bili_record_upload` |
| OBS 运行机 | Windows；OBS 实际加载脚本目录：`D:\Documents\Code\python\obsscript` |
| NAS | 运行 Redis 和 Node-RED `biliup 直接 v2`，保存录制/上传文件 |
| 共享目录 | Windows `X:` 映射 NAS；`X:\record\OBS\source` 对应 NAS `/mnt/record/OBS/source` |

**关键事实：OBS 运行在 Windows，除了访问 Redis，也可以读取共享/本地文件。** OBS 脚本能通过 `get_rec_path()` 拿到录制文件产出路径，因此该路径可以作为跨组件共享的全局配置中心。具体路径和 Windows/NAS 映射待补充确认。

## 2. 当前生产链路

1. OBS 停止录制，`obs_scripts/handle_stop.py` 更新 `obs:record`，并把任务 `RPUSH` 到 `biliup:render-list`。
2. `win_scripts/enqueue_render.ps1`、`Add-UploadQueue` 也会把任务推入同一个队列。
3. NAS 上的 Node-RED flow `biliup 直接 v2` 从 `biliup:render-list` `BLPOP` 任务。
4. Node-RED 在 `/mnt/record/OBS/source` 解析文件，执行 `biliup append`。
5. 失败任务进入 `biliup:upload-failed`。

注意：

- Node-RED flow 不在本仓库内，当前也没有接入 profile、BVID 绑定校验和上传开关。
- 仓库内 OBS 和 PowerShell 侧已实现 `profile` 与 `bvidProfiles`；未绑定 BVID 的 view API 校验只在 `upload_video.ps1` 参考实现中生效。
- `win_scripts/render_video.ps1` 和 `win_scripts/upload_video.ps1` 是历史路径，不要对生产 Redis 运行。
- `biliup:upload-list`、`biliup:render-failed` 是 legacy。

## 3. Redis 键

| 键 | 用途 |
| --- | --- |
| `biliup:render-list` | 直接上传队列，元素为 JSON；OBS 可追加可选 `profile` |
| `biliup:plugin-enabled` | 插件总开关；缺失/`1` 启用，`0`/`false`/`off` 停用 |
| `biliup:upload-enabled` | 上传总开关；缺失/`1` 启用，`0`/`false`/`off` 停用 |
| `biliup:processing:uploading` | 当前直接上传任务 |
| `biliup:upload-failed` | 上传失败任务，保留原始 JSON |
| `obs:record` | OBS 录制状态（`stop` / `paused`） |
| `obs:status` | OBS 脚本加载状态 |

有效上传状态：`biliup:plugin-enabled AND biliup:upload-enabled`。

## 4. OBS 脚本

- 仓库源文件：`obs_scripts/handle_stop.py`
- 实际部署文件：`D:\Documents\Code\python\obsscript\handle_stop.py`
- 修改仓库文件后，必须复制到部署目录并在 OBS 中重载脚本，否则线上 OBS 仍运行旧逻辑。
- OBS 属性面板当前包含：
  - `BVID to upload` / `要上传的 BVID`
  - `Auto enqueue recordings` / `自动入队录制`（本地自动入队开关）
  - `Upload profile` / `上传账号`（从 `profiles.json` 生成的下拉框）
  - `Reload profiles from config` / `从配置重新加载账号`
  - `Redis host` / `Redis port` / `Redis database`（中文：`Redis 主机` / `Redis 端口` / `Redis 数据库`）
- 配置页自动跟随 OBS 界面语言：`zh-*` 显示简体中文，其他或读取失败显示英文；不增加语言选择属性，语言不进入队列或脚本设置。
- 本地开关 `plugin_enabled` 与 Redis `biliup:plugin-enabled` 取 AND；本地开关只影响当前 OBS。
- 本地或 Redis 开关停用时，OBS 仍更新 `obs:record=stop`，但不自动入队。
- 选择 profile 时，队列 JSON 增加可选 `profile`；选择空值时省略。
- BVID 有 `bvidProfiles` 绑定时，OBS 会自动切换/纠正 profile；停止时仍不一致则跳过入队。
- OBS 脚本要求 Python 3.6+，并安装 `redis` 包。

## 5. Profile / 账号约定（已确认）

- `profile` 使用 B 站 UID 字符串，例如 `3465585`。
- cookie 文件命名：`biliup-<UID>.json`。
- 默认账号是自己的账号，由全局 `profiles.json` 的 `defaultProfile` 指定。
- 无 profile 时：BVID 有绑定时用绑定 UID，否则用全局 `defaultProfile`；BVID 存在但仍没有 effective profile 时失败关闭，不再回退 biliup 默认 `cookies.json`。
- 账号解析顺序：
  1. `bvidProfiles` 显式绑定；有绑定时必须使用绑定 UID；
  2. 任务 profile；
  3. 全局 `defaultProfile`；
  4. BVID 存在但没有 effective profile 时失败关闭，不使用 biliup 默认 cookie。
- cookie 解析顺序：
  1. `Profiles.<UID>.CookieFile` 显式映射；
  2. `<CookieDirectory>/biliup-<UID>.json`；
  3. 找不到就失败关闭，推入 `biliup:upload-failed`，绝不换账号。
- 未绑定 BVID 由上传端调用 view API 校验 `data.owner.mid`；owner 不一致、API 失败或缺少 owner 都失败关闭。
- OBS 下拉框显示 B 站用户名，数据来自全局 `profiles.json`。
- `(uploader default)` 表示不写 profile，交给上传端按绑定/`defaultProfile`/view API 解析；BVID 存在时不会直接回退 biliup 默认 cookie。
- OBS 对已绑定 BVID 会自动切换/纠正 profile，停止录制仍不一致时跳过入队。
- 仓库内 OBS 和 PowerShell 侧已实现；Node-RED 更新前会忽略 `profile`/`bvidProfiles`。

## 6. 全局配置中心（已落地）

用户确认：配置中心放在 OBS 录制产出路径，OBS 可直接读取。

位置：

- Windows：`X:\record\OBS\source\.biliup\profiles.json`
- NAS：`/mnt/record/OBS/source/.biliup/profiles.json`
- 登录状态：`X:\record\OBS\source\.biliup\auth\biliup-<UID>.json`
- NAS 登录状态：`/mnt/record/OBS/source/.biliup/auth/biliup-<UID>.json`

由用户手动维护，不做自动 sync 脚本。OBS、上传端、Node-RED 只读。

当前实际内容：

```json
{
  "version": 1,
  "defaultProfile": "3465585",
  "profiles": [
    { "uid": "3465585", "name": "vicat_47" },
    { "uid": "6499366", "name": "四野八重樱" }
  ],
  "bvidProfiles": {}
}
```

当前 auth 目录：

```text
X:\record\OBS\source\.biliup\auth\biliup-3465585.json   # vicat_47，默认账号
X:\record\OBS\source\.biliup\auth\biliup-6499366.json   # 四野八重樱
```

- 默认账号的旧文件 `X:\record\OBS\source\cookies.json` 仍保留，兼容尚未更新的旧 flow；Node-RED 切换后可以删除。
- 新账号原先在 `X:\record\OBS\source\1\cookies.json`，已移动到 auth 目录，空目录 `1` 已删除。

约定：

- `profile` 的值就是 B 站 UID 字符串。
- `name` 只用于 OBS 下拉框显示。
- `bvidProfiles` 是可选的 BVID -> UID 映射；BVID 必须匹配 `^BV[0-9A-Za-z]+$`（区分大小写），UID 必须在 `profiles` 中。
- 非法 BVID、未知 UID、重复键忽略并记录日志；没有该字段时全部走 view API 校验。
- `defaultProfile` 放全局配置，不再放在 `upload.config.psd1`。
- 不存 cookie 内容、密码、token，也不写死 Windows/NAS 的 cookie 绝对路径。
- cookie 按各机器本地的 `CookieDirectory` + `biliup-<UID>.json` 解析。
- OBS 下拉框显示 `name (uid)`，队列写 UID；`(uploader default)` 表示不写 profile。
- 替换 OBS 原来的 `profile_choices` 手动名单。
- 全局配置存在时作为 profile 白名单；不在列表里的 profile 上传端失败关闭。
- 配置缺失/损坏时 OBS 只显示 `(uploader default)` 并记录日志；上传端按无 profile 规则回退。
- 手动修改配置后，OBS 需要重载脚本或点“Reload profiles from config”。
- `auth` 子目录需要收紧 ACL、排除公开备份，并排除录制目录清理。

## 7. 部署与编码约束

- PowerShell 5.1+；`.ps1` / `.psm1` / `.psd1` 使用 UTF-8 with BOM + LF。
- `.bat` 使用 ASCII + CRLF；Python / Markdown 使用 UTF-8 无 BOM + LF。
- 不提交 `win_scripts/render.config.psd1`、`win_scripts/upload.config.psd1`、`bvid.txt` 或任何 cookie 文件。
- 入队是生产动作；实验时用 `-WhatIf` / `-DryRun` 或测试 Redis。
- Node-RED 更新前，`biliup:upload-enabled` 不会阻止生产上传；`biliup:plugin-enabled` 只能阻止 OBS 新增任务，已入队任务仍会被旧 flow 上传。
- Node-RED 更新前，生产 flow 也不会校验 `bvidProfiles` 或调用 view API；BVID/profile 绑定只在 OBS 入队前和 `upload_video.ps1` 参考实现中强制。

## 8. 待补充

- NAS 地址、Redis host/port/database。
- `auth` 目录在 NAS 上的权限/ACL，以及 Node-RED 容器能否读取。
- Node-RED flow/配置的实际位置和维护方式，以及它是否读取 `.biliup/profiles.json`。
- 其他机器、共享目录或部署脚本。

## 9. BVID 与 profile 绑定（已实现仓库侧）

一个 BVID 只属于一个 B 站账号，因此上传该 BVID 时必须使用对应账号的 profile。任务 JSON 仍然同时携带 `bvid` 和 `profile`，并在入队前和上传前校验。

绑定来源：

- 显式映射：`profiles.json` 的 `bvidProfiles`，格式 `BVID -> UID`。
- 兜底校验：未绑定 BVID 调用 `https://api.bilibili.com/x/web-interface/view?bvid=<BVID>`，要求 `data.owner.mid` 等于 effective profile。

OBS 行为：

- BVID 有绑定：自动切换 `upload_profile` 到绑定 UID；用户手选其他 UID 会被纠正并记录日志。
- 停止录制时再校验；仍不一致则只更新 `obs:record=stop`，不向 `biliup:render-list` 入队，日志记录 BVID、绑定 UID、当前 UID。
- BVID 未绑定：保留当前 profile 并允许入队，由上传端 API 校验。
- BVID 为空：不应用绑定；清空 BVID 后不会残留旧绑定。

上传端行为（`PerfectBili.Common` 1.1.6 / `upload_video.ps1` 参考实现）：

- 解析顺序：`bvidProfiles` -> 任务 profile -> `defaultProfile`。
- 绑定不一致、未绑定 BVID 没有 effective profile、API 失败、owner 不一致都失败关闭。
- 失败时在设置 `biliup:processing:uploading` 和调用 biliup 之前抛出，原始任务 JSON 推入 `biliup:upload-failed`。
- 状态、失败列表和通知保留 `bvid` 和 effective `profile`。

当前实际配置的 `bvidProfiles` 为空对象，等用户提供目标 BVID 后再填写。仓库内 OBS 脚本已实现上述行为，但 `D:\Documents\Code\python\obsscript` 部署目录尚未更新；需要用户明确说“部署”后再复制并重载。Node-RED flow 尚未接入同样的映射/API 校验。

## 10. 变更记录

- 2026-12-05：创建本文件，记录 OBS/NAS 分工、当前直接上传链路、Redis 开关和 profile 约定草案。
- 2026-12-05：补充 OBS 可读取录制产出路径的关键事实，以及基于该路径的全局配置中心草案。
- 2026-12-05：确认全局配置中心位于 `X:\record\OBS\source\.biliup\profiles.json`，手动维护，替换 OBS 手动名单，`defaultProfile` 放全局。
- 2026-12-05：创建 `.biliup\auth`，写入 `biliup-3465585.json`（vicat_47，默认）和 `biliup-6499366.json`（四野八重樱）；`profiles.json` 已写入实际 UID/显示名。
- 2026-12-05：实现 `bvidProfiles` 绑定：OBS 自动切换/阻止不匹配，`PerfectBili.Common` 增加绑定解析和 `Get-BiliupBvidOwner`，`upload_video.ps1` 对未绑定 BVID 调用 view API 并失败关闭；`profiles.json` 增加空 `bvidProfiles`，等待用户填写实际 BVID。
- 2026-12-06：OBS 配置页增加自动 i18n：根据 `obs_get_locale()` 显示中文/英文，翻译静态标签和上传账号下拉项；不增加语言设置，队列和绑定行为不变。代码已更新，部署目录需在用户确认后重载。
