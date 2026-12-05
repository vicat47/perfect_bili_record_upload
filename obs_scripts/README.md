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
  ],
  "bvidProfiles": {
    "BV1xxxxxxxxx": "123456789",
    "BV1yyyyyyyyy": "987654321"
  }
}
```

- `profile` 是 B 站 UID 字符串，只允许小写字母、数字、点、下划线和连字符。
- `name` 只用于 OBS 下拉框显示，不进入队列。
- `defaultProfile` 是全局默认账号；OBS 显示为 `(uploader default: 主账号)`。
- `bvidProfiles` 是可选的 BVID 到 UID 映射；键必须匹配 `^BV[0-9A-Za-z]+$`（区分大小写），值必须是 `profiles` 中已有的 UID。
- 配置只包含 UID、显示名和 BVID，不写 cookie 内容、密码或绝对路径。
- 重复 UID、非法 UID、默认 UID 不在列表中会被忽略，并在 OBS 日志说明。
- 非法 BVID、绑定到未知 UID、重复的 `bvidProfiles` 键会被忽略并记录日志，不影响其他绑定。
- 没有 `bvidProfiles` 或映射为空时，所有 BVID 都按“未绑定”处理。
- 配置缺失或 JSON 损坏时，OBS 只显示 `(uploader default)`，不会中断录制。

手动修改 `profiles.json` 后，点击 OBS 属性面板里的 **Reload profiles from config**，或重载脚本。

## BVID 绑定

BVID 有显式绑定（`bvidProfiles`）时，OBS 会强制使用绑定 UID：

- 输入/粘贴已绑定 BVID 后，`Upload profile` / `上传账号` 自动切换到绑定 UID，并写回 OBS 设置。
- 用户在下拉框选择其他 profile 时，会立即纠正回绑定 UID，并在 OBS 日志记录原选择。
- 停止录制时再校验一次；如果当前 profile 仍与绑定不一致，只更新 `obs:record=stop`，**不向 `biliup:render-list` 入队**，日志记录 BVID、绑定 UID 和当前 UID。
- BVID 未绑定：保留当前 profile 选择并允许入队，由上传端调用 B 站 view API 校验 `owner.mid`。
- BVID 为空：不应用绑定；清空 BVID 后不会再用旧 BVID 的绑定。

OBS 只做本地绑定和入队拦截；未绑定 BVID 的 API 校验、cookie 选择和失败关闭由上传端负责。这些行为需要把本仓库脚本部署到 OBS 实际加载目录并重载后才会生效。Node-RED 更新前，生产 flow 仍可能忽略 `profile` 和 `bvidProfiles`。

登录状态放在 `.biliup\auth\biliup-<UID>.json`，由上传端读取；OBS 不读取 cookie。`auth` 子目录需要收紧 ACL、排除公开备份，并排除录制目录清理。

## 配置页语言（i18n）

配置页标签自动跟随 OBS 当前界面语言：

- `zh-*`：显示简体中文。
- 其他 locale 或读取 locale 失败：显示英文。
- 不增加语言选择属性，语言不写入脚本设置，也不进入队列 JSON。
- 静态标签和上传账号下拉框中的 `(uploader default)`、带名称默认账号、`not in config` 提示都会翻译。
- OBS 切换界面语言后，如果已打开的属性页没有立即刷新，重新打开脚本属性或重载脚本即可；队列、Redis 键和 BVID/profile 绑定行为不受影响。

## 属性面板

| 属性 | 说明 |
| --- | --- |
| `BVID to upload` / `要上传的 BVID` | 目标 BVID，写入队列的 `bvid` |
| `Auto enqueue recordings` / `自动入队录制` | 本地自动入队开关，默认开启；与 Redis `biliup:plugin-enabled` 取 AND |
| `Upload profile` / `上传账号` | 从全局配置生成，显示 `用户名 (UID)`；包含 `(uploader default)` / `（上传端默认账号）` |
| `Reload profiles from config` / `从配置重新加载账号` | 重新读取 `profiles.json`，不改变当前 UID；新绑定在下次 BVID 变化时自动切换，停止录制时仍不一致会阻止入队 |
| `Redis host` / `Redis port` / `Redis database`（中文：`Redis 主机` / `Redis 端口` / `Redis 数据库`） | 队列所在 Redis |

如果当前选择的 UID 已从 `profiles.json` 移除，下拉框会保留 `UID (not in config)`，不会自动切换到其他账号。

## 录制停止行为

`handle_stop.py` 会在录制停止时：

- 先更新 `obs:record=stop`
- 如果 BVID 有绑定但当前 profile 仍不一致，只记录 BVID、绑定 UID、当前 UID，并跳过入队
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

OBS 只负责写入 UID；上传端按共享 `profiles.json` 的 `bvidProfiles`/`defaultProfile`/白名单和本地 `biliup-<UID>.json` 选择 cookie。未绑定 BVID 必须由上传端调用 view API 校验 owner；Node-RED 更新前会忽略 `profile` 和 `bvidProfiles`，不会改变上传账号。

## 部署

修改 `handle_stop.py` 后需要复制到 OBS 实际加载的脚本目录（本机为 `D:\Documents\Code\python\obsscript`），然后在 OBS 中重载脚本，否则线上 OBS 仍运行旧逻辑。

可以用 stub 测试验证配置解析和绑定行为，不需要启动 OBS：

```bash
python obs_scripts/tests/test_handle_stop_stub.py -v
```

OBS 脚本属性里的 Redis host / port / database 需要和 `win_scripts/render.config.psd1` 指向同一个 Redis。
