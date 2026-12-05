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

- Node-RED flow 不在本仓库内，当前也没有接入 profile 和上传开关。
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
  - `BVID will be upload`
  - `Auto enqueue recordings`（本地自动入队开关）
  - `Upload profiles (comma separated, e.g. alice,bob)`
  - `Upload profile`（下拉框）
  - `redis host` / `redis port` / `redis database`
- 本地开关 `plugin_enabled` 与 Redis `biliup:plugin-enabled` 取 AND；本地开关只影响当前 OBS。
- 本地或 Redis 开关停用时，OBS 仍更新 `obs:record=stop`，但不自动入队。
- 选择 profile 时，队列 JSON 增加可选 `profile`；选择空值时省略。
- OBS 脚本要求 Python 3.6+，并安装 `redis` 包。

## 5. Profile / 账号约定（已确认）

- `profile` 使用 B 站 UID 字符串，例如 `3465585`。
- cookie 文件命名：`biliup-<UID>.json`。
- 默认账号是自己的账号，由全局 `profiles.json` 的 `defaultProfile` 指定。
- 无 profile 时：先用全局 `defaultProfile`；全局配置缺失或没有默认值时回退 biliup 默认 `cookies.json`。
- 账号解析顺序：
  1. `Profiles.<UID>.CookieFile` 显式映射；
  2. `<CookieDirectory>/biliup-<UID>.json`；
  3. 找不到就失败关闭，推入 `biliup:upload-failed`，绝不换账号。
- OBS 下拉框显示 B 站用户名，数据来自全局 `profiles.json`。
- `(uploader default)` 表示不写 profile，交给上传端默认账号。
- 仓库内 OBS 和 PowerShell 侧已实现；Node-RED 更新前会忽略 `profile`。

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
  ]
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

## 8. 待补充

- NAS 地址、Redis host/port/database。
- `auth` 目录在 NAS 上的权限/ACL，以及 Node-RED 容器能否读取。
- Node-RED flow/配置的实际位置和维护方式，以及它是否读取 `.biliup/profiles.json`。
- 其他机器、共享目录或部署脚本。

## 9. BVID 与 profile 绑定（待确认）

用户明确：BVID 和 profile 是关联的，存在绑定关系。

已确定的部分：

- 一个 BVID 属于唯一的 B 站账号，因此上传该 BVID 时必须使用对应账号的 profile。
- 任务 JSON 仍然同时携带 `bvid` 和 `profile`；不能只靠上传失败来兜底，应该在入队前或上传前校验。

待确认：

- 绑定关系维护在哪里：`profiles.json` 增加 `bvidProfiles` 映射，还是上传时调用 B 站 view API 查 `owner.mid`。
- OBS 输入 BVID 时，是否自动切换/锁定对应 profile。
- BVID/profile 不匹配时：阻止入队、自动纠正 profile，还是只告警。
- 未配置绑定的 BVID 是允许继续，还是必须先用 API/手动配置确认。

## 10. 变更记录

- 2026-12-05：创建本文件，记录 OBS/NAS 分工、当前直接上传链路、Redis 开关和 profile 约定草案。
- 2026-12-05：补充 OBS 可读取录制产出路径的关键事实，以及基于该路径的全局配置中心草案。
- 2026-12-05：确认全局配置中心位于 `X:\record\OBS\source\.biliup\profiles.json`，手动维护，替换 OBS 手动名单，`defaultProfile` 放全局。
- 2026-12-05：创建 `.biliup\auth`，写入 `biliup-3465585.json`（vicat_47，默认）和 `biliup-6499366.json`（四野八重樱）；`profiles.json` 已写入实际 UID/显示名。
