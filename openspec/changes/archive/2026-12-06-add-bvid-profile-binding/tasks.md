# Tasks

## 1. OpenSpec 规划

- [x] 1.1 创建 proposal、design、tasks 和 `bvid-profile-binding` spec delta，并用本机 `openspec-cn validate add-bvid-profile-binding --strict` 验证

## 2. 共享配置与 Common

- [x] 2.1 `Read-BiliupProfileConfig` 解析并校验 `bvidProfiles`，非法 BVID/未知 UID 记录警告
- [x] 2.2 `Resolve-BiliupProfile` 增加 `Bvid`，实现绑定优先、任务 profile 不一致失败、无 effective profile 失败
- [x] 2.3 新增 `Get-BiliupBvidOwner`（view API + 可选 cookie），更新导出和模块版本

## 3. OBS

- [x] 3.1 `handle_stop.py` 加载 `bvidProfiles`，BVID 变化/加载时自动切换 profile
- [x] 3.2 用户手选不匹配 profile 时纠正并记录；停止录制仍不匹配时跳过入队
- [x] 3.3 用 stub 测试覆盖绑定命中、手选纠正、停止阻止、未绑定允许

## 4. 上传端

- [x] 4.1 `upload_video.ps1` 调用带 `-Bvid` 的解析逻辑；未绑定 BVID 调用 view API 校验 owner
- [x] 4.2 API 失败、owner 不一致、无 effective profile 时推 `biliup:upload-failed`，不执行 biliup
- [x] 4.3 用临时 cookie/配置和测试替身验证映射命中、API 成功/失败、失败列表路径

## 5. 文档与示例

- [x] 5.1 更新 `docs/profiles.example.json`、`obs_scripts/README.md`、`win_scripts/README.md`、`docs/architecture.md`、`MEMORY.md`、`CHANGELOG.md`
- [x] 5.2 更新 `docs/node-red-profile.md`，说明 `bvidProfiles`、view API 兜底和失败关闭

## 6. 集成验证

- [x] 6.1 运行 `python -m py_compile obs_scripts/handle_stop.py` 和 OBS stub 测试
- [x] 6.2 解析所有 PowerShell 文件，检查 BOM/LF，并在 PowerShell 5.1/7 下运行 Common 测试
- [x] 6.3 用本机 `openspec-cn validate add-bvid-profile-binding --strict` 验证，并检查 `git status`

## Workflow follow-up

- 等用户验收后再 archive 本次 OpenSpec change。
- 用户明确说“部署”时，把更新后的 `handle_stop.py` 复制到 `D:\Documents\Code\python\obsscript` 并重载。
- Node-RED flow 在时间窗口实现同样的绑定/API 校验。
