# Design

## Context

OBS `handle_stop.py` 已经支持本地自动入队开关和 profile 下拉框，但 profile 名单来自属性面板里的 `profile_choices` 手动文本。用户确认 OBS 可以读取录制产出目录，因此可以把 profile 名单移到 `<RecFilePath>\.biliup\profiles.json`，让 OBS 显示 B 站用户名，并为上传端和 Node-RED 提供同一份配置。

当前 Windows 录制目录为 `X:\record\OBS\source`，NAS 对应 `/mnt/record/OBS/source`。这个文件由用户手动维护，不做自动同步。

## Goals / Non-Goals

**Goals:**

- OBS 从共享 `profiles.json` 读取 UID、显示名和默认 UID。
- 删除 OBS 手动 `profile_choices`，下拉框显示 `用户名 (UID)`。
- 支持手动刷新配置，不要求重启 OBS。
- 配置缺失/损坏时安全降级，不影响录制。
- 继续使用本地开关 + Redis `biliup:plugin-enabled` 的 AND 规则。

**Non-Goals:**

- 不自动生成或同步 `profiles.json`；用户手动维护。
- 不在 OBS 内读取 cookie，也不调用 B 站 API。
- 不实现上传端按 profile 选账号；那属于 `add-upload-profile-and-switch`。
- 不修改 Node-RED flow。

## Decisions

### 1. 配置文件和路径

固定使用 OBS 录制产出目录下的隐藏子目录：

```text
Windows: X:\record\OBS\source\.biliup\profiles.json
NAS:     /mnt/record/OBS/source/.biliup/profiles.json
```

OBS 通过 `get_rec_path()` 推导路径，不增加可配置路径。这样录制目录换了，配置文件跟着走；Node-RED 的 `SOURCE_DIR` 也能直接读到同一份文件。使用 `.biliup` 子目录而不是直接放在视频目录，避免和录像文件混在一起，也不会被视频扩展名扫描。

### 2. 配置格式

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

- `version` 可选，当前不解析，仅保留扩展空间。
- `defaultProfile` 是全局默认 UID；空或缺失表示没有全局默认。
- `profiles` 是数组；每项必须有 `uid`，`name` 可选。
- UID 必须匹配 profile 规则 `^[a-z0-9][a-z0-9._-]{0,63}$`。
- 重复 UID 只保留第一项；非法项记录日志并忽略。
- `defaultProfile` 不在 `profiles` 列表中时视为未设置，记录日志。
- 文件只包含 UID/显示名，不包含 cookie 内容、密码或绝对路径。

### 3. OBS 读取和刷新

- `script_load` 调用 `load_profile_config()`，读取失败返回空配置，不抛异常。
- `script_properties` 用当前配置生成下拉框；如果还没有加载过配置，会尝试加载一次。
- 增加 `Reload profiles from config` 按钮，回调重新读取文件并重建下拉框。
- `script_update` 不重新读文件，只更新当前选择和开关；避免每次改设置都访问共享目录。
- 读取使用 `encoding='utf-8-sig'`，兼容 Windows 编辑器可能写入的 BOM。
- 配置缺失/损坏时只显示 `(uploader default)`；不会阻止 OBS 录制。

### 4. 下拉框和选择保留

- 第一项固定为 `(uploader default)`，值为空字符串。如果 `defaultProfile` 有对应显示名，标签为 `(uploader default: 主账号)`。
- 其余项显示 `显示名 (UID)`；没有显示名时显示 UID。
- 下拉框的值是 UID 字符串，不是显示名。
- 当前选择的 UID 不在新配置中时，保留为 `UID (not in config)`，不自动切换到其他账号。上传端会按全局白名单失败关闭，避免静默换号。
- 选择 `(uploader default)` 时队列不写 `profile`，上传端使用全局 `defaultProfile` 或回退 biliup 默认 cookie。

### 5. 与上传端的边界

OBS 只负责读取名单和写入 UID。上传端如何把 UID 映射到 `biliup-<UID>.json`、如何处理未知 UID、如何读取全局 `defaultProfile`，由 `add-upload-profile-and-switch` 定义。OBS 不读取 cookie，也不校验 cookie 是否存在。

### 6. 本地开关保持原语义

`plugin_enabled` 仍是 OBS 本地开关，和 Redis `biliup:plugin-enabled` 取 AND。profile 配置读取失败不影响本地开关；关停时仍更新 `obs:record=stop`，只是不自动入队。

## Risks / Trade-offs

- **录制目录被清理会删掉 `.biliup`** → 文档要求备份或把配置纳入清理例外；OBS 读取失败只降级，不崩溃。
- **手动维护可能写错 JSON** → 读取失败记录日志并降级；文档提供示例和验证方法。
- **共享目录读取延迟或权限问题** → 只在加载/刷新时读取，不阻塞每次录制停止；失败时只显示默认项。
- **默认 UID 与上传端配置不一致** → 全局配置是默认来源；上传端仍应校验 UID 存在并解析 cookie。
- **选择被移除后仍保留** → 标记 `not in config`，上传端失败关闭，避免静默换号。
- **旧的手动 `profile_choices` 设置残留** → 代码不再读取；文档说明已废弃。

## Migration Plan

1. 在 `X:\record\OBS\source\.biliup\` 创建 `profiles.json`，填入自己的 UID、显示名和 `defaultProfile`。
2. 部署新版 `handle_stop.py` 到 OBS 脚本目录并重载。
3. 确认 OBS 属性面板出现 `(uploader default: 主账号)` 和 profile 列表；选择自己的 UID。
4. 停止一次录制，检查 `biliup:render-list` 的 JSON 是否包含 `profile`；选择 `(uploader default)` 时不包含。
5. 修改 `profiles.json` 后点“Reload profiles from config”，确认列表更新。
6. 回滚：恢复旧版 `handle_stop.py`，或把 `upload_profile` 设为 `(uploader default)`；队列未知字段不影响旧消费者。

## Open Questions

- 实际 UID、显示名和 `defaultProfile` 由用户填写。
- 上传端和 Node-RED 何时读取同一份配置，属于 `add-upload-profile-and-switch` 的排期。
