# Node-RED profile 对接说明

## 状态

本文档定义后续 Node-RED `biliup 直传 v2` flow 如何按 profile 选择 biliup 账号，并校验 BVID 归属。**当前 flow 尚未修改**；在时间窗口完成更新前：

- 任务 JSON 中的 `profile` 会被旧 flow 忽略，上传仍使用 flow 当前的默认 cookie（当前为 `<SOURCE_DIR>/cookies.json`）。
- `bvidProfiles` 不会被旧 flow 读取，BVID/profile 不匹配只会在 biliup 侧暴露。
- 仓库内 OBS 脚本已实现已绑定 BVID 的自动切换/阻止，但实际部署目录仍是旧版；部署并重载后才会生效。未绑定 BVID 的 view API 校验只存在于仓库内 `upload_video.ps1` 参考实现。
- 生产直接上传仍由旧 flow 完成；Node-RED 更新前，本变更不会改变生产上传账号。

## 共享配置

profile 名单、默认账号和 BVID 绑定来自 OBS 录制目录下的：

```text
<SOURCE_DIR>/.biliup/profiles.json
```

文件由用户手动维护，示例见 [`profiles.example.json`](./profiles.example.json)：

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

约定：

- `profile` 是 B 站 UID 字符串，必须是 `^[a-z0-9][a-z0-9._-]{0,63}$`。
- `defaultProfile` 是任务没有 profile、且 BVID 没有显式绑定时使用的账号。
- `profiles` 是白名单；不在列表里的 UID 必须失败关闭。
- `bvidProfiles` 是可选的 BVID 到 UID 映射。BVID 必须匹配 `^BV[0-9A-Za-z]+$`（区分大小写），UID 必须存在于 `profiles`。
- 非法 BVID、绑定到未知 UID、重复的 `bvidProfiles` 键会被忽略并记录日志，不影响其他绑定。
- 没有 `bvidProfiles` 或映射为空时，所有 BVID 都按“未绑定”处理。
- 文件只包含 UID、显示名和 BVID，不包含 cookie 内容、密码或 token。
- 重复 UID、非法 UID、默认 UID 不在列表时忽略并记录日志。

## BVID 归属校验

上传端按以下顺序解析 effective profile：

1. 先查 `bvidProfiles`。BVID 有绑定：
   - effective profile 必须是绑定 UID；
   - 任务没有 `profile` 时使用绑定 UID；
   - 任务 `profile` 与绑定不一致时失败关闭，不调用 biliup。
2. BVID 没有绑定：
   - 任务有 `profile` 时使用任务 UID；
   - 任务没有 `profile` 时使用 `defaultProfile`；
   - 仍然没有 effective profile 时失败关闭，不能回退 biliup 默认 `cookies.json`。
3. 未绑定 BVID 必须调用 B 站 view API 校验 owner：

   ```text
   GET https://api.bilibili.com/x/web-interface/view?bvid=<BVID>
   ```

   - 校验 HTTP 成功、`code == 0`、`data.owner.mid` 存在；
   - `owner.mid` 必须等于 effective profile；
   - 可带 effective profile 的 cookie，提高未公开/审核中稿件的可读性；
   - Node-RED 运行环境需要启用 TLS 1.2。
4. owner 不一致、API 超时或网络错误、返回非 0、缺少 `data.owner.mid`、没有 effective profile：全部失败关闭，不执行 biliup。

显式映射优先，减少网络请求和抖动；API 只处理新增或未登记的 BVID。API 失败不做自动重试，避免坏任务循环。

## Cookie 约定

Node-RED 所在 NAS 使用本地 cookie 目录，例如：

```text
<SOURCE_DIR>/.biliup/auth/biliup-123456789.json
<SOURCE_DIR>/.biliup/auth/biliup-987654321.json
```

规则：

1. 先查 flow 配置中的 `Profiles.<UID>.CookieFile` 显式映射；
2. 否则使用 `<CookieDirectory>/biliup-<UID>.json`；
3. 找不到就失败关闭，绝不回退其他账号或 biliup 默认 cookie。

cookie 文件不应提交到仓库，也不要写进 flow JSON 或日志。view API 的 Cookie 请求头从 cookie JSON 的 `cookie_info.cookies` 构造，日志只能记录 cookie 路径，不能记录内容。

## 上传端必须实现的行为

1. 读取 `profiles.json`，得到 `defaultProfile`、`profiles` 和 `bvidProfiles`。
2. 先按 `bvidProfiles` 解析 effective profile；BVID 有绑定时不得改用其他 UID。
3. BVID 未绑定时按任务 profile -> `defaultProfile` 解析，并调用 view API 校验 `owner.mid`。
4. 以下情况不执行 `biliup`，把原始任务 JSON 推入 `biliup:upload-failed`，通知中包含 `bvid`、`profile` 和失败原因：
   - 任务 profile 与绑定不一致；
   - 任务 profile 不在白名单、UID 非法或 cookie 缺失；
   - 没有 effective profile；
   - view API 失败、返回非 0 或缺少 owner；
   - owner 与 effective profile 不一致。
5. 解析成功后执行：

   ```text
   biliup -u <cookie文件> append <BiliupArgs> --vid <bvid> <file>
   ```

   `-u` 必须在 `append` 之前。

6. `biliup:processing:uploading` 保留 `bvid` 和 effective `profile`；失败列表保留原始 JSON；通知包含 `bvid` 和 `profile`。
7. 只有没有 `bvid` 的历史任务才允许不传 `-u` 并使用 biliup 默认 cookie；新任务必须携带 `bvid`，上传端应拒绝空 BVID。

## 与开关的关系

- 开关 flow 更新时不必处理 profile，但必须保留任务原始 JSON，不要丢掉未知字段。
- profile flow 更新可以独立于开关 flow；建议先更新开关检查，再更新 profile 映射和 BVID 校验。
- 上传关闭时任务在队列中累积，profile 和 bvid 原样保留；恢复消费后再解析账号并校验 owner。

## 上线顺序

1. 确认 `profiles.json` 和 `biliup-<UID>.json` 在 NAS 上可读；需要显式绑定的 BVID 先写入 `bvidProfiles`。
2. 在测试队列准备这些任务：
   - 已绑定 BVID，任务无 profile；
   - 已绑定 BVID，任务 profile 与绑定不一致；
   - 未绑定 BVID，任务 profile 与 owner 一致；
   - 未绑定 BVID，任务 profile 与 owner 不一致；
   - 未绑定 BVID，API 查询失败或没有 effective profile。
3. 在 Node-RED 时间窗口更新 flow：
   - 读取共享 `profiles.json` 的 `defaultProfile`、`profiles`、`bvidProfiles`；
   - 实现映射优先和 view API 兜底；
   - 按 effective UID 拼 `-u`；
   - 失败时保留原始 JSON 并通知。
4. 用测试队列验证：
   - 绑定命中时使用绑定 UID，且不调用 view API；
   - 绑定不一致、owner 不一致、API 失败、没有 profile 都进入 `biliup:upload-failed`；
   - 开关关闭时不消费任务。
5. 切换生产并观察一轮任务。

## 回滚

- 恢复旧 flow 即可；旧 flow 会忽略未知的 `profile` 和 `bvidProfiles`。
- 移除 `bvidProfiles` 可恢复为“所有 BVID 都走 view API 校验”。
- 不要通过回退到其他 cookie 来“修复”未知 profile 或 owner 不一致；应让任务进入失败列表后人工处理。
