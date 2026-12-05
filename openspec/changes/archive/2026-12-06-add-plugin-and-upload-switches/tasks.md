# Tasks

## 1. OpenSpec 规划

- [x] 1.1 创建 proposal、design、tasks 和 `plugin-switch` / `upload-switch` spec delta，并用本机 `openspec-cn validate add-plugin-and-upload-switches --strict` 验证通过

## 2. 公共开关逻辑

- [x] 2.1 `PerfectBili.Common` 增加 `Get-PluginSwitchState`、`Test-PluginEnabled`、`Get-UploadSwitchState`、`Test-UploadEnabled`，更新导出和版本，导入模块确认函数可用
- [x] 2.2 在 `CHANGELOG.md` 记录 Common 模块版本和开关能力

## 3. OBS 插件总开关

- [x] 3.1 `obs_scripts/handle_stop.py` 在录制停止回调中读取 `biliup:plugin-enabled`，停用或读取失败时跳过 RPUSH，运行 `python -m py_compile obs_scripts/handle_stop.py` 验证
- [x] 3.2 新增 `win_scripts/plugin_switch.ps1`，实现默认 `-Status`、`-On`、`-Off`、Redis 覆盖参数和 `-DryRun`，用 PowerShell Parser 验证
- [x] 3.3 更新 `obs_scripts/README.md`，说明插件总开关和部署要求

## 4. 上传总开关

- [x] 4.1 新增 `win_scripts/upload_switch.ps1`，状态同时显示插件开关、上传开关和有效状态，用 PowerShell Parser 验证
- [x] 4.2 `upload_video.ps1` 每轮 BLPOP 前检查有效上传状态并使用 5 秒超时轮询，用代码审阅和 `-ValidateOnly` 验证
- [x] 4.3 更新 `win_scripts/README.md` 和根 `README.md`，写清两个开关的层级、命令和边界

## 5. 配置与架构文档

- [x] 5.1 更新 `render.config.example.psd1`，补充 Redis 可选连接参数说明
- [x] 5.2 更新 `docs/architecture.md` 的 Redis 键、开关语义和生产生效前置条件
- [x] 5.3 新增 `docs/node-red-switches.md`，定义 Node-RED 后续开关检查契约、上线顺序和回滚方式

## 6. 集成验证

- [x] 6.1 解析所有 `.ps1` / `.psm1` 文件并检查 `.ps1` / `.psm1` / `.psd1` 的 UTF-8 BOM 和 LF
- [x] 6.2 运行 `python -m py_compile obs_scripts/handle_stop.py`，确认 Markdown/Python 无 BOM
- [x] 6.3 用测试 Redis 或 `-DryRun` 验证两个开关脚本和 `upload_video.ps1 -ValidateOnly`，不写生产 Redis、不执行上传
- [x] 6.4 再次运行本机 `openspec-cn validate add-plugin-and-upload-switches --strict` 并检查 `git status`，确认保留用户未提交的 `RenderVideo.psm1` 和 `AGENTS.md`

## Workflow follow-up

- 等用户验收后再 archive 本次 OpenSpec change；本次不执行 archive。
- 在 Node-RED 时间窗口更新 `biliup 直接 v2` flow，按 `docs/node-red-switches.md` 实施并做生产验证。
- profile 账号标识变更仍保留在 `add-upload-profile-and-switch` 草案中，待开关验收后另排期。
