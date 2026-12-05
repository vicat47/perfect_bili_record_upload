# Node-RED profile 对接说明

## 状态

本文档定义后续 Node-RED `biliup 直接 v2` flow 如何按 profile 选择 biliup 账号。**当前 flow 尚未修改**；在时间窗口完成更新前：

- 任务 JSON 中的 `profile` 会被旧 flow 忽略，上传仍使用 flow 当前的默认 cookie。
- OBS 已经可以写入 `profile`，但不会改变实际上传账号。
- `upload_video.ps1` 的 profile 映射只是仓库内参考实现，不替代生产 Node-RED。

## 共享配置

profile 名单和默认账号来自 OBS 录制目录下的：

```text
/mnt/record/OBS/source/.biliup/profiles.json
```

文件由用户手动维护，示例见 [`profiles.example.json`](./profiles.example.json)：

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

约定：

- `profile` 是 B 站 UID 字符串，必须是 `^[a-z0-9][a-z0-9._-]{0,63}$`。
- `defaultProfile` 是任务没有 profile 时使用的账号。
- `profiles` 是白名单；不在列表里的 UID 必须失败关闭。
- 文件只包含 UID 和显示名，不包含 cookie 内容、密码或 token。
- 重复 UID、非法 UID、默认 UID 不在列表时忽略并记录日志。

## Cookie 约定

Node-RED 所在 NAS 使用本地 cookie 目录，例如：

```text
/mnt/record/OBS/source/.biliup/auth/biliup-123456789.json
/mnt/record/OBS/source/.biliup/auth/biliup-987654321.json
```

规则：

1. 先查 flow 配置中的 `Profiles.<UID>.CookieFile` 显式映射；
2. 否则使用 `<CookieDirectory>/biliup-<UID>.json`；
3. 找不到就失败关闭，绝不回退其他账号或 biliup 默认 cookie。

cookie 文件不应提交到仓库，也不要写进 flow JSON 或日志。

## 上传端必须实现的行为

1. 读取 `profiles.json`，得到 `defaultProfile` 和白名单。
2. 任务有 `profile` 时使用该 UID；没有时使用 `defaultProfile`。
3. 任务有 profile 但不在白名单、UID 非法或 cookie 缺失时：
   - 不执行 `biliup`；
   - 把原始任务 JSON 推入 `biliup:upload-failed`；
   - 通知中包含 profile 和失败原因。
4. 解析成功后执行：
   ```text
   biliup -u <cookie文件> append <BiliupArgs> --vid <bvid> <file>
   ```
   `-u` 必须在 `append` 之前。
5. `biliup:processing:uploading` 保留 profile；失败列表保留原始 JSON；通知包含 profile。
6. 没有 profile 且没有 `defaultProfile` 时，保持旧行为：不传 `-u`，使用 biliup 默认 `cookies.json`。

## 与开关的关系

- 开关 flow 更新时不必处理 profile，但必须保留任务原始 JSON，不要丢掉未知字段。
- profile flow 更新可以独立于开关 flow；建议先更新开关检查，再更新 profile 映射。
- 上传关闭时任务在队列中累积，profile 原样保留；恢复消费后再解析账号。

## 上线顺序

1. 确认 `profiles.json` 和 `biliup-<UID>.json` 在 NAS 上可读。
2. 在测试队列放一条无 profile 任务和一条带 UID 任务。
3. 在 Node-RED 时间窗口更新 flow：
   - 读取共享 `profiles.json`；
   - 解析默认账号和白名单；
   - 按 UID 拼 `-u`；
   - 失败时保留原始 JSON 并通知。
4. 用测试队列验证：
   - 无 profile 任务使用 `defaultProfile`；
   - 带 UID 任务使用对应 cookie；
   - 未知 UID、缺失 cookie、非法 UID 进入 `biliup:upload-failed`；
   - 开关关闭时不消费任务。
5. 切换生产并观察一轮任务。

## 回滚

- 恢复旧 flow 即可；未知 `profile` 字段会被旧 flow 忽略。
- 如果需要恢复默认账号行为，可以删除 `defaultProfile`，或把任务改为不带 profile。
- 不要通过回退到其他 cookie 来“修复”未知 profile；应让任务进入失败列表后人工处理。
