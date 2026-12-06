# Node-RED 开关对接说明

## 状态

本文档定义后续 Node-RED `biliup 直传 v2` flow 需要实现的开关契约，**当前 flow 尚未修改**。在 Node-RED 时间窗口完成更新前：

- `biliup:plugin-enabled` 只能阻止 OBS 新增自动入队任务，已经进入 `biliup:render-list` 的任务仍会被旧 flow 上传。
- `biliup:upload-enabled` 对生产 Node-RED 不生效；仓库内的 `upload_video.ps1` 会遵守，但它不是当前生产上传端。
- 需要在 Node-RED 更新前紧急停止上传时，继续使用现有的停 flow / 停 Node-RED 方式，不能只依赖 `upload_switch.ps1 -Off`。紧急停止：在编辑器禁用 `biliup 直传 v2` tab，或按本地 `node_red/deployment.local.json` 的 SSH/容器信息执行 `docker stop <container>`；恢复用 `docker start`。停容器前确认 `biliup:processing:uploading` 为空，避免截断上传。

## Redis 键

| 键 | 类型 | 说明 |
| --- | --- | --- |
| `biliup:plugin-enabled` | String | 插件总开关。控制 OBS 自动入队；关闭时上传也视为关闭。 |
| `biliup:upload-enabled` | String | 上传总开关。控制上传端是否消费任务。 |

取值规则（两个键相同）：

- 键缺失、空值、`1` 或其他非停用值：启用。
- `0`、`false`、`off`（不区分大小写，忽略首尾空白）：停用。

有效上传状态：

```text
effective_upload = plugin_enabled AND upload_enabled
```

只有两个键都启用时，Node-RED 才能从 `biliup:render-list` 取任务。

## 上传端必须实现的行为

1. **每次 BLPOP 前检查开关**。先读取两个键并计算有效上传状态；停用时不要执行 `BLPOP`，等待后重新检查。
2. **使用有超时的 BLPOP**。不要使用无限阻塞的 `BLPOP ... 0`，否则开关关闭后仍可能取走任务。建议 5 秒超时，最多一个轮询周期内响应开关变化。
3. **任务执行中关闭开关**。当前正在执行的上传任务允许完成；下一个任务不得再取出。
4. **读取失败时失败关闭**。任一开关读取失败时，不要取任务；记录错误并重试。状态未知时按停用处理。
5. **保留任务原始 JSON**。失败时把原始任务（包括未来可能增加的字段）推入 `biliup:upload-failed`，不要重新拼装丢字段。

## 开关检查示例逻辑

以下为伪代码，实际节点实现可用 Function 节点、全局配置或环境变量：

```javascript
function isEnabled(raw) {
    if (raw === null || raw === undefined) return true;
    const value = String(raw).trim().toLowerCase();
    return !["0", "false", "off"].includes(value);
}

const pluginEnabled = isEnabled(await get("biliup:plugin-enabled"));
const uploadEnabled = isEnabled(await get("biliup:upload-enabled"));
const effectiveUpload = pluginEnabled && uploadEnabled;
```

注意 Redis 客户端返回 `null` 与空字符串时要按启用处理；只有明确读到停用值才停用。

## 生产切换顺序

1. 部署仓库侧脚本和更新后的 OBS `handle_stop.py`。两个键都不存在时行为不变。
2. 在测试 Redis 上验证 `plugin_switch.ps1`、`upload_switch.ps1` 和 `upload_video.ps1 -ValidateOnly`。
3. 在 Node-RED 时间窗口修改 flow：
   - 增加两个键的读取和有效状态计算；
   - 把 `BLPOP ... 0` 改为有超时轮询；
   - 停用时跳过取任务并记录日志；
   - 保持失败列表和通知逻辑不变。
4. 用测试队列验证：
   - 两键缺失时正常上传；
   - `biliup:upload-enabled=0` 时不取任务；
   - `biliup:plugin-enabled=0` 且上传键为 `1` 时仍不取任务；
   - 恢复两个键后继续消费；
   - Redis 读取失败时不取任务。
5. 切换生产并观察一轮任务。

## 回滚

- 恢复上传：执行 `upload_switch.ps1 -On`，并把 `biliup:plugin-enabled` 设为 `1`（或删除两个键）。
- 回退 Node-RED：恢复旧 flow 即可；仓库侧脚本和 Redis 键向后兼容，不会阻断旧 flow。
- 仓库侧脚本可保留，两个键缺失时行为与改动前一致。

## 与 profile 变更的关系

OBS 从 `<SOURCE_DIR>\.biliup\profiles.json` 读取 profile 名单，并把选中的 B 站 UID 写入队列 JSON；上传端按 profile 选择 biliup 账号的映射属于 `add-upload-profile-and-switch` 变更，当前 Node-RED flow 会忽略该字段。

- 更新开关 flow 时不需要处理 profile，但 MUST 保留任务原始 JSON，不要把未知字段丢掉。
- 后续 profile 变更会让 Node-RED 读取同一份 `profiles.json`，按 UID 解析 `biliup-<UID>.json`；在它完成前，profile 只是队列标识，不改变上传账号。
- 完整契约见 [`node-red-profile.md`](./node-red-profile.md)。
- 测试时如果发现任务 JSON 中的 `profile` 被 flow 重写丢失，应在开关 flow 中先修复透传。
