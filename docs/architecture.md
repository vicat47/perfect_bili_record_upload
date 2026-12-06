# 架构与数据流

## 总览

```mermaid
flowchart LR
    OBS[OBS 录制停止<br/>obs_scripts/handle_stop.py] -->|RPUSH| RL[biliup:render-list]
    ENQ[append_render_redis.bat<br/>enqueue_render.ps1] -->|RPUSH| RL
    PIPE[Split-Video | Add-UploadQueue] -->|RPUSH| RL
    RL -->|BLPOP| DF[Node-RED biliup 直传 v2]
    DF -->|biliup append| BILI[Bilibili]
    DF -.失败.-> UF[biliup:upload-failed]
    OLD[旧 biliup:upload-list flow] -.已禁用.-> BILI
```

## 组件

| 组件 | 作用 |
| --- | --- |
| `obs_scripts/handle_stop.py` | OBS 录制停止时更新 `obs:record`，在本地开关和 Redis 插件开关都启用时把最新录制文件推入 `biliup:render-list`；可在属性面板选择 profile |
| `win_scripts/enqueue_render.ps1` | 手动/拖拽把文件推入 `biliup:render-list` |
| `win_scripts/append_render_redis.bat` | 拖拽入口，调用 `enqueue_render.ps1` |
| `win_scripts/plugin_switch.ps1` | 查询/切换插件总开关 `biliup:plugin-enabled` |
| `win_scripts/upload_switch.ps1` | 查询/切换上传总开关 `biliup:upload-enabled` |
| `win_scripts/render_video.ps1` | 历史渲染 worker；当前部署已不使用 |
| `win_scripts/upload_video.ps1` | 历史上传 worker；旧 `biliup:upload-list` flow 已禁用；保留 BVID/profile 绑定和 view API 校验的参考实现 |
| `win_scripts/RenderVideo/` | 纯编码/拆分模块，不依赖 Redis、通知或上传 |
| `win_scripts/PerfectBili.Common/` | 公共日志、微信通知、Redis CLI 封装、开关读取、profile/BVID 解析、view API 校验、`Add-UploadQueue` 入队 |
| Node-RED `biliup 直传 v2` | 从 `biliup:render-list` 取任务，直接 `biliup append` 上传 source/拆分文件 |

## 队列与状态键

| 键 | 类型 | 说明 |
| --- | --- | --- |
| `biliup:render-list` | List | 待直接上传任务，元素为 JSON：`{"filename":"...","bvid":"BV..."}`；OBS 可选择性地追加 `profile`（B 站 UID）；当前 Node-RED flow 忽略 `profile` / `bvidProfiles` |
| `biliup:plugin-enabled` | String | 插件总开关；缺失/`1` 启用，`0`/`false`/`off` 停用。停用时 OBS 不自动入队，上传也视为停用 |
| `biliup:upload-enabled` | String | 上传总开关；缺失/`1` 启用，`0`/`false`/`off` 停用。停用时上传端不消费任务 |
| `biliup:processing:rendering` | String | 历史渲染任务状态（保留） |
| `biliup:upload-list` | List | 旧渲染输出队列，已禁用 |
| `biliup:processing:uploading` | String | 当前直接上传任务；当前 flow 写 `{filename,bvid}`，不含 `profile` |
| `biliup:render-failed` | List | 历史渲染失败任务（保留） |
| `biliup:upload-failed` | List | 上传失败的任务；当前 flow 用 `{filename,bvid}` 重建，会丢掉 `profile` 等未知字段 |
| `obs:record` | String | OBS 录制状态（`stop` / `paused`） |
| `obs:status` | String | OBS 脚本加载状态 |

失败列表是新增的，便于排查和手动重试；不会自动重试，避免坏任务无限循环。

`Invoke-RedisCli` 统一使用 UTF-8 读写 Redis，中文文件名和路径在 Windows PowerShell 5.1 下也不会乱码。

## 当前直接上传流程

1. OBS 停止、`enqueue_render.ps1` 或 `Split-Video | Add-UploadQueue` 把任务推入 `biliup:render-list`。
2. Node-RED `biliup 直传 v2` 从 `biliup:render-list` `BLPOP` 取任务。
3. 在 `<SOURCE_DIR>` 解析文件；如果文件名是 `_split_n`，直接上传该分段；如果是原始文件名，则按顺序寻找 `_split_1..N`。
4. 写入 `biliup:processing:uploading`，执行 `biliup append`（当前用 `-u <SOURCE_DIR>/cookies.json`）。
5. 成功后清理状态；失败时推入 `biliup:upload-failed`。

OBS 属性面板可以选择 `profile` 并写入任务 JSON；仓库内 `handle_stop.py` 在 BVID 有 `bvidProfiles` 绑定时会自动切换到绑定 UID，停止录制时仍不一致则跳过入队（部署并重载 OBS 脚本后生效）。当前 Node-RED flow 尚未按 profile 选择上传账号，也尚未校验 BVID/profile 绑定；profile 暂时只是标识，上传账号映射和 API 校验待时间窗口实现。当前生产 flow 固定使用 `<SOURCE_DIR>/cookies.json`，不读取 `biliup-<UID>.json`。

`upload_video.ps1` 作为仓库内参考实现已经接入绑定校验：先查 `bvidProfiles`，未绑定时调用 `https://api.bilibili.com/x/web-interface/view?bvid=<BVID>` 校验 `data.owner.mid`；API 失败、owner 不一致或没有 effective profile 时，在设置 processing 和调用 biliup 之前失败关闭，原始任务 JSON 进入 `biliup:upload-failed`。

旧的 `biliup:upload-list` flow 已禁用，不再使用 `<LEGACY_OUTPUT_DIR>`。

Node-RED 非敏感资产已纳管到 `node_red/`：按 tab 的 flow、global config/subflow、uibuilder、palette 和 manifest。通过 Admin API 做 DryRun、按 tab 部署和回滚，默认 DryRun；详见 [`../node_red/README.md`](../node_red/README.md)。本变更不改变 flow 行为。

## 插件与上传开关

两个开关都是 Redis String，缺失或 `1` 表示启用，`0` / `false` / `off` 表示停用：

| 开关 | 作用 | 关闭后的行为 |
| --- | --- | --- |
| `biliup:plugin-enabled` | OBS 插件总开关 | OBS 仍录制并更新 `obs:record`，但停止自动推入 `biliup:render-list`；上传端也视为上传停用 |
| `biliup:upload-enabled` | 上传总开关 | 上传端不消费任务，任务在 `biliup:render-list` 累积 |

有效上传状态是 `biliup:plugin-enabled AND biliup:upload-enabled`。上传开关关闭时，录制、手动入队和渲染不受影响。

OBS 属性面板还提供本地开关 `plugin_enabled` 和 profile 选择：

- 自动入队要求本地开关 `plugin_enabled` 和 Redis `biliup:plugin-enabled` 都启用；本地开关只影响当前 OBS，不写入 Redis。
- OBS 从 `<录制产出目录>\.biliup\profiles.json` 读取 profile 名单；Windows 为 `<SOURCE_DIR>\.biliup\profiles.json`，NAS 为 `<SOURCE_DIR>/.biliup/profiles.json`。
- 下拉框显示 `用户名 (UID)`，值仍是 UID；选择 `(uploader default)` 时不写 `profile`。
- `profiles.json` 由用户手动维护，包含 `defaultProfile`、`profiles`（`uid`、`name`）和可选的 `bvidProfiles`（`BVID -> UID`）；修改后在 OBS 点“Reload profiles from config”或重载脚本。
- `bvidProfiles` 的 BVID 必须匹配 `^BV[0-9A-Za-z]+$`（区分大小写），UID 必须存在于 `profiles`；非法键、未知 UID、重复键忽略并记录日志。
- OBS 配置页自动跟随 OBS 界面语言：`zh-*` 显示简体中文，其他或读取失败显示英文；语言只影响标签显示，不影响队列和绑定。
- Node-RED 更新前，生产上传仍忽略 profile 和 `bvidProfiles`；仓库内 `upload_video.ps1` 已作为参考实现按 UID 解析 cookie，并对未绑定 BVID 调用 view API。

全局配置示例见 [`profiles.example.json`](./profiles.example.json)，上传端读取同一份配置的契约见 [`node-red-profile.md`](./node-red-profile.md)。

管理命令：

```powershell
.\win_scripts\plugin_switch.ps1 -Status
.\win_scripts\plugin_switch.ps1 -Off
.\win_scripts\upload_switch.ps1 -Status
.\win_scripts\upload_switch.ps1 -Off
```

两个脚本默认读取 `render.config.psd1`，可用 `-RedisHost` / `-RedisPort` / `-RedisDatabase` / `-RedisCliPath` 覆盖，并支持 `-DryRun` 预览写入。

**生产生效前置条件**：当前生产上传由 NAS 上的 Node-RED `biliup 直传 v2` 完成，该 flow 尚未检查这两个键。Node-RED 更新前，`biliup:upload-enabled` 不会阻止生产上传，`biliup:plugin-enabled` 只能阻止 OBS 新增任务，已入队任务仍会被旧 flow 上传。对接契约见 [`node-red-switches.md`](./node-red-switches.md)。

## 历史渲染流程

1. `render_video.ps1` 从 `biliup:render-list` `BLPOP` 取任务。
2. 写入 `biliup:processing:rendering`。
3. 根据 `render.config.psd1` 的 `InputPath` 解析输入文件，调用 `Invoke-VideoRender`。
4. 成功后：
   - 通知微信
   - 删除 `biliup:processing:rendering`
   - 推入 `biliup:upload-list`（除非 `-noUpload`）
5. 失败时：
   - 通知微信
   - 删除 `biliup:processing:rendering`
   - 推入 `biliup:render-failed`

`-waitForNewTask` 使用 `BLPOP ... 0` 常驻等待；不加时使用 5 秒超时，队列空闲后退出，可配合 `-shutdown`。

## 历史上传流程

1. `upload_video.ps1` 先检查插件/上传开关，有效上传停用时等待；启用时从 `biliup:upload-list` `BLPOP` 取任务。
2. 写入 `biliup:processing:uploading`。
3. 根据 `upload.config.psd1` 的 `OutputPath` 解析文件，执行：
   `biliup append <BiliupArgs> --vid <bvid> <file>`
4. 成功后通知微信并清理状态。
5. 失败时通知微信、清理状态，并推入 `biliup:upload-failed`。

## 配置

- `win_scripts/render.config.psd1`：Redis、输入/输出目录、通知、编码参数。
- `win_scripts/upload.config.psd1`：Redis、输出目录、通知、biliup 参数、`ProfileConfigPath`、cookie 目录和显式 profile 映射。
- `<SOURCE_DIR>\.biliup\profiles.json`：共享 profile 配置，包含 `defaultProfile`、UID/显示名列表和可选的 `bvidProfiles` 绑定；由用户手动维护。
- `<SOURCE_DIR>\.biliup\auth\biliup-<UID>.json`：登录 cookie，敏感文件；权限应收紧并排除公开备份。
- `plugin_switch.ps1` / `upload_switch.ps1` 默认读取 `render.config.psd1`，并支持可选的 `RedisPort` / `RedisDatabase` / `RedisCliPath`。
- 真实配置、cookie 文件和 `profiles.json` 都不提交仓库；仓库只保留示例。
- 通知地址是完整 URL，支持 `basic` / `bearer` / `none`。
- 通知 JSON 统一为 `{ "target": "...", "content": "..." }`；旧上传脚本的 `para` 格式已不再使用。

## 编码与拆分

- 编码由 `RenderVideo` 模块完成，默认 `h264_nvenc`、`-cq 19`、20M 目标码率、30M 上限。
- 进度使用 `ffmpeg -progress pipe:1` 解析后显示，默认开启，`-NoProgress` 关闭。
- 快速拆分使用 `Split-Video`，内部是一次 `-f segment -segment_times ... -c copy` 调用。
- `-c copy` 只能在关键帧处切，实际切点可能有偏差；同一 GOP 内的多个时间点可能被合并，函数会报错并保留已生成文件。
- 拆分/渲染产物可以通过 `PerfectBili.Common` 的 `Add-UploadQueue` 管道入队：
  `Split-Video ... | Add-UploadQueue -Bvid BV... -RedisHost ...`。每个分段一条 JSON，默认只包含 `filename` 和 `bvid`。
- NAS 上的 Node-RED 上传流程只接受文件名（不能是 `X:\...`），并按 `SOURCE_DIR` 解析；所以拆分产物应输出到 `<SOURCE_DIR>`（Windows 侧 `<SOURCE_DIR>`）。

## 部署建议

- 代码放在本仓库；实际配置放在部署机的 `win_scripts/*.config.psd1`。
- 渲染 worker 和上传 worker 可以分别运行在不同机器，只要连同一个 Redis。
- 建议用计划任务/开机启动让 `render_video.ps1 -waitForNewTask` 和 `upload_video.ps1` 常驻。
- 日志目录、输出目录需要提前规划磁盘空间。
