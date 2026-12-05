OBS 脚本仅支持 Python 3.6+（OBS 内置 Python）。

需要安装依赖：

```bash
pip install redis
```

## 全局 profile 配置

OBS 不再维护手动 profile 名单，而是读取录制产出目录下的共享配置：

```text
Windows: X:\record\OBS\source\.biliup\profiles.json
NAS:     /mnt/record/OBS/source/.biliup/profiles.json
```

文件由用户手动维护，示例见 [`../docs/profiles.example.json`](../docs/profiles.example.json)：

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

- `profile` 是 B 站 UID 字符串，只允许小写字母、数字、点、下划线和连字符。
- `name` 只用于 OBS 下拉框显示，不进入队列。
- `defaultProfile` 是全局默认账号；OBS 显示为 `(uploader default: 主账号)`。
- 配置只包含 UID 和显示名，不写 cookie 内容、密码或绝对路径。
- 重复 UID、非法 UID、默认 UID 不在列表中会被忽略，并在 OBS 日志说明。
- 配置缺失或 JSON 损坏时，OBS 只显示 `(uploader default)`，不会中断录制。

手动修改 `profiles.json` 后，点击 OBS 属性面板里的 **Reload profiles from config**，或重载脚本。

登录状态放在 `.biliup\auth\biliup-<UID>.json`，由上传端读取；OBS 不读取 cookie。`auth` 子目录需要收紧 ACL、排除公开备份，并排除录制目录清理。

## 属性面板

| 属性 | 说明 |
| --- | --- |
| `BVID will be upload` | 目标 BVID，写入队列的 `bvid` |
| `Auto enqueue recordings` | 本地自动入队开关，默认开启；与 Redis `biliup:plugin-enabled` 取 AND |
| `Upload profile` | 从全局配置生成，显示 `用户名 (UID)`；包含 `(uploader default)` |
| `Reload profiles from config` | 重新读取 `profiles.json`，不改变当前 UID |
| `redis host` / `redis port` / `redis database` | 队列所在 Redis |

如果当前选择的 UID 已从 `profiles.json` 移除，下拉框会保留 `UID (not in config)`，不会自动切换到其他账号。

## 录制停止行为

`handle_stop.py` 会在录制停止时：

- 先更新 `obs:record=stop`
- 检查本地开关 `plugin_enabled` 和 Redis 插件总开关 `biliup:plugin-enabled`
- 两者都启用时，从 OBS 录制目录挑选最新的视频文件（`.mkv` / `.mp4` / `.flv` / `.ts` / `.mov`）并推入 Redis 的 `biliup:render-list`
- 任一侧停用或 Redis 读取失败时，只在 OBS 日志说明原因，不自动入队

Redis 插件总开关取值：缺失或 `1` 启用，`0` / `false` / `off` 停用。关闭任一插件开关不影响 OBS 录制，但上传端也会把有效上传状态视为停用；手动入队和渲染 worker 不受影响。

## 队列 JSON

选择 `(uploader default)` 时保持旧格式：

```json
{"filename":"2025-08-17_21-35-28.mkv","bvid":"BV..."}
```

选择 UID 时增加可选字段：

```json
{"filename":"2025-08-17_21-35-28.mkv","bvid":"BV...","profile":"123456789"}
```

OBS 只负责写入 UID；上传端按共享 `profiles.json` 的 `defaultProfile`/白名单和本地 `biliup-<UID>.json` 选择 cookie。Node-RED 更新前会忽略 `profile`，不会改变上传账号。

## 部署

修改 `handle_stop.py` 后需要复制到 OBS 实际加载的脚本目录（本机为 `D:\Documents\Code\python\obsscript`），然后在 OBS 中重载脚本，否则线上 OBS 仍运行旧逻辑。

OBS 脚本属性里的 Redis host / port / database 需要和 `win_scripts/render.config.psd1` 指向同一个 Redis。
