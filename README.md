# 完美的 bilibili 录制方案

## why

一条龙服务，还可以多机操作，爽爆！

## what

依赖如下组件：

- redis
- ffmpeg
- obs
- smb
- [biliup-rs](https://github.com/biliup/biliup-rs)

数据流：

1. OBS 录制停止后，脚本把录制文件推入 `biliup:render-list`。
2. Windows 渲染 worker 取任务，用 ffmpeg 编码，把结果推入 `biliup:upload-list`。
3. Windows 上传 worker 取任务，用 `biliup append` 上传到 Bilibili。

```mermaid
flowchart LR
    OBS[OBS 录制停止] -->|RPUSH| RL[biliup:render-list]
    ENQ[拖拽/手动入队] -->|RPUSH| RL
    RL -->|BLPOP| RW[render_video.ps1]
    RW -->|ffmpeg| MP4[(MP4)]
    RW -->|RPUSH| UL[biliup:upload-list]
    UL -->|BLPOP| UW[upload_video.ps1]
    UW -->|biliup append| BILI[Bilibili]
```

> 当前生产链路已改为 OBS/脚本直接入队 `biliup:render-list`，由 NAS 上的 Node-RED `biliup 直传 v2` 上传；上面的渲染/上传 worker 流程属于历史说明。当前架构以 [`docs/architecture.md`](./docs/architecture.md) 为准。

![流程图](./README.assets/flow.drawio.svg)

## 目录结构

```text
perfect_bili_record_upload
├─ README.md
├─ CHANGELOG.md
├─ docs/
│  ├─ architecture.md          # 架构、队列、部署
│  ├─ ffmpeg-notes.md          # 历史 ffmpeg 命令记录
│  └─ render-video-module.md   # RenderVideo 模块设计
├─ obs_scripts/                # OBS Python 脚本
│  ├─ README.md
│  ├─ handle_stop.py           # 录制停止 -> 推入渲染队列
│  └─ load_config.py
├─ win_scripts/                # Windows 端脚本
│  ├─ RenderVideo/             # 纯编码/拆分模块
│  ├─ PerfectBili.Common/      # 日志、通知、Redis 公共模块
│  ├─ append_render_redis.bat  # 拖拽入队入口
│  ├─ enqueue_render.ps1       # 入队实现
│  ├─ plugin_switch.ps1        # 插件总开关
│  ├─ upload_switch.ps1        # 上传总开关
│  ├─ render_video.ps1         # 渲染 worker
│  ├─ upload_video.ps1         # 上传 worker
│  ├─ render.config.example.psd1
│  ├─ upload.config.example.psd1
│  └─ README.md
└─ docker/
   └─ uploader/
```

## 快速开始

### 1. 安装依赖

- 安装 Redis、ffmpeg、OBS、biliup。
- 确保 `ffmpeg`、`ffprobe`、`redis-cli`、`biliup` 在 PATH 中。
- 确认 ffmpeg 带 `h264_nvenc`（或改用 `libx264`）。

### 2. 准备配置

```powershell
cd win_scripts
Copy-Item .\render.config.example.psd1 .\render.config.psd1
Copy-Item .\upload.config.example.psd1 .\upload.config.psd1
# 编辑两个配置文件
```

两个真实配置文件都被 `.gitignore` 忽略，不会提交到仓库。

### 3. 检查环境

```powershell
.\render_video.ps1 -ValidateOnly
.\upload_video.ps1 -ValidateOnly
```

### 4. 启动 worker

```powershell
# 渲染端：常驻等待新任务
.\render_video.ps1 -waitForNewTask

# 上传端：另开一个窗口
.\upload_video.ps1
```

### 5. 加入任务

- 让 OBS 脚本 `obs_scripts/handle_stop.py` 在录制停止时自动入队。
- 或者把视频拖到 `win_scripts/append_render_redis.bat`。
- 或者手动执行：

  ```powershell
  .\win_scripts\enqueue_render.ps1 'D:\record\a.mkv'
  ```

### 6. 控制自动入队和上传

两个 Redis 开关默认启用（键缺失或值为 `1`），写 `0` / `false` / `off` 停用：

| 键 | 作用 | 关闭后 |
| --- | --- | --- |
| `biliup:plugin-enabled` | OBS 插件总开关 | OBS 仍录制，但停止自动入队；上传端也视为上传停用 |
| `biliup:upload-enabled` | 上传总开关 | 上传端不消费任务，任务在队列中累积 |

有效上传状态是 `biliup:plugin-enabled AND biliup:upload-enabled`。关闭上传开关不影响录制、手动入队和渲染。

OBS 属性面板还提供本地开关和 profile 选择：

- 本地开关 `Auto enqueue recordings` 与 Redis `biliup:plugin-enabled` 取 AND；本地开关只影响当前 OBS。
- OBS 从 `<SOURCE_DIR>\.biliup\profiles.json` 读取 profile 名单，显示 `用户名 (UID)`；选择 `(uploader default)` 时不写 `profile`。
- `profiles.json` 由用户手动维护，包含 `defaultProfile`、`profiles` 和可选的 `bvidProfiles`（BVID -> UID）；修改后在 OBS 点 `Reload profiles from config` 或重载脚本。
- 仓库内 OBS 脚本会在 BVID 已绑定时自动切换/锁定绑定 UID；停止录制仍不一致时跳过入队（部署并重载后生效）。未绑定 BVID 由上传端调用 view API 校验 owner。
- 登录状态放在 `<SOURCE_DIR>\.biliup\auth\biliup-<UID>.json`，由上传端读取，OBS 不读取 cookie。
- profile 值是 B 站 UID；Node-RED 更新前只会写入队列，不改变上传账号，也不会校验 BVID 绑定。

示例见 [`docs/profiles.example.json`](./docs/profiles.example.json)，说明见 [`obs_scripts/README.md`](./obs_scripts/README.md)。

```powershell
.\win_scripts\plugin_switch.ps1 -Status
.\win_scripts\plugin_switch.ps1 -Off
.\win_scripts\upload_switch.ps1 -Status
.\win_scripts\upload_switch.ps1 -Off
```

当前生产上传由 NAS 上的 Node-RED `biliup 直传 v2` flow 完成，该 flow 尚未检查开关。Node-RED 更新前，上传开关不会阻止生产上传，插件总开关只能阻止 OBS 新增任务。详见 [`docs/node-red-switches.md`](./docs/node-red-switches.md)。

## 主要组件

| 组件 | 说明 |
| --- | --- |
| `obs_scripts/handle_stop.py` | OBS 停止录制时按本地/Redis 开关决定是否入队，可携带 B 站 UID profile；已绑定 BVID 会锁定 profile |
| `win_scripts/render_video.ps1` | 取渲染任务，调用 `Invoke-VideoRender` 编码 |
| `win_scripts/upload_video.ps1` | 取上传任务，调用 `biliup append` |
| `win_scripts/enqueue_render.ps1` | 手动/拖拽入队 |
| `win_scripts/plugin_switch.ps1` | 查询/切换插件总开关 `biliup:plugin-enabled` |
| `win_scripts/upload_switch.ps1` | 查询/切换上传总开关 `biliup:upload-enabled` |
| `win_scripts/RenderVideo/` | 编码、快速拆分、媒体信息、环境检查 |
| `win_scripts/PerfectBili.Common/` | 日志、微信通知、Redis CLI 封装、开关读取 |

## RenderVideo 模块

模块可单独使用，不依赖 Redis / 微信 / 上传：

```powershell
Import-Module .\win_scripts\RenderVideo\RenderVideo.psd1

# 编码
Invoke-VideoRender -InputPath .\a.mkv -OutputPath .\out\a.mp4 -FastStart

# 按 10:00 / 20:00 快速拆分（-c copy）
Split-Video -InputPath .\a.mkv -TimePoint 10:00, 20:00

# 只输出 10:00-20:00（不输出开头和结尾）
Split-Video -InputPath .\a.mkv -TimePoint 10:00, 20:00 -OnlyInner

# 检查 ffmpeg / NVENC
Test-RenderEnvironment | Format-List
```

默认显示 ffmpeg 风格进度；`-NoProgress` 关闭。
完整参数见 [`win_scripts/RenderVideo/README.md`](./win_scripts/RenderVideo/README.md)。

## Redis 键

| 键 | 用途 |
| --- | --- |
| `biliup:render-list` | 待上传任务（Node-RED direct flow，可带 B 站 UID profile；BVID 绑定由上传端校验） |
| `biliup:plugin-enabled` | 插件总开关；关闭时 OBS 不自动入队，上传也视为停用 |
| `biliup:upload-enabled` | 上传总开关；关闭时上传端不消费任务 |
| `biliup:processing:rendering` | 当前渲染任务（历史） |
| `biliup:upload-list` | 待上传任务 |
| `biliup:processing:uploading` | 当前上传任务 |
| `biliup:render-failed` | 渲染失败任务 |
| `biliup:upload-failed` | 上传失败任务 |
| `obs:record` / `obs:status` | OBS 状态 |

## 注意事项

1. PowerShell 脚本（`.ps1` / `.psm1` / `.psd1`）统一使用 **UTF-8 with BOM**，同时兼容 Windows PowerShell 5.1 和 PowerShell 7。
2. `.bat` 文件保持 ASCII / CRLF，避免中文 Windows 下的编码问题。
3. 真实配置 `render.config.psd1` / `upload.config.psd1` 不要提交；仓库只保留 `*.example.psd1`。
4. 执行 PowerShell 脚本需要调整策略，例如：
   `Set-ExecutionPolicy -Scope CurrentUser RemoteSigned`
5. `Split-Video` 使用 `-c copy`，只能按关键帧切；需要精确切点请重新编码。
6. 渲染/上传失败的任务会进入 `biliup:render-failed` / `biliup:upload-failed`，不会自动重试。

## 文档

- [架构与数据流](./docs/architecture.md)
- [Node-RED 资产纳管](./node_red/README.md)
- [Node-RED 开关对接说明](./docs/node-red-switches.md)
- [RenderVideo 模块设计](./docs/render-video-module.md)
- [FFmpeg 历史命令](./docs/ffmpeg-notes.md)

## 参考

1. [tporadowski | redis](https://github.com/tporadowski/redis)
2. [biliup | biliup-rs](https://github.com/biliup/biliup-rs)
3. [Niek | OBS-web](https://github.com/Niek/obs-web)
4. [Python Scripting - Pulling audio source information](https://obsproject.com/forum/threads/python-scripting-pulling-audio-source-information.142254/)
