# Tasks

> 本变更暂缓实施，等 `add-plugin-and-upload-switches` 和 `add-obs-plugin-controls` 验收后再开始。OBS 侧的全局 profile 配置读取已由 `add-obs-plugin-controls` 交付，不在本变更重复。

## 1. OpenSpec 规划

- [x] 1.1 将 profile 契约更新为 B 站 UID、共享 `profiles.json`、`biliup-<UID>.json` 和全局 `defaultProfile`，并用本机 `openspec-cn validate add-upload-profile-and-switch --strict` 验证

## 2. 公共逻辑与 PowerShell 生产者

- [x] 2.1 `PerfectBili.Common` 增加 `Test-UploadProfileName`、`Resolve-BiliupProfile` 和全局 `profiles.json` 读取逻辑，更新导出/版本，并用临时配置测试
- [x] 2.2 `win_scripts/enqueue_render.ps1` 增加 `-Profile`，用 `-DryRun` 验证带/不带 UID 的 JSON
- [x] 2.3 `Add-UploadQueue` 增加 `-Profile`，把 `profile` 加入保留字段，用 `-WhatIf -Profile` 和 `-Metadata @{ profile = 'x' }` 验证 payload 与报错

## 3. 上传账号解析

- [x] 3.1 更新 `upload.config.example.psd1`，加入 `ProfileConfigPath`、`CookieDirectory`、`Profiles` 示例和注释
- [x] 3.2 `upload_video.ps1` 读取共享 `profiles.json`、按 UID 解析 `biliup-<UID>.json`、执行 `biliup -u`，并用临时配置和假 biliup 验证默认/白名单/未知账号路径

## 4. 渲染透传

- [x] 4.1 `render_video.ps1` 在 processing、上传任务和通知中透传 UID，用 PowerShell Parser 和代码审阅验证无 profile 分支

## 5. 配置与文档

- [x] 5.1 更新 `render.config.example.psd1`、根 `README.md`、`docs/architecture.md`、`win_scripts/README.md` 和 `CHANGELOG.md`
- [x] 5.2 新增 Node-RED profile 对接说明，定义共享 `profiles.json`、UID、`biliup-<UID>.json`、默认/白名单、失败关闭和上线顺序
- [x] 5.3 增加 `docs/profiles.example.json` 并在文档中说明 Windows/NAS 路径

## 6. 集成验证

- [x] 6.1 解析所有 `.ps1` / `.psm1` 文件并检查 `.ps1` / `.psm1` / `.psd1` 的 UTF-8 BOM 和 LF
- [x] 6.2 用 `-WhatIf` / `-DryRun` 验证 Add-UploadQueue、enqueue_render 和配置示例，不写生产 Redis、不执行上传
- [x] 6.3 再次运行本机 `openspec-cn validate add-upload-profile-and-switch --strict` 并检查 `git status`

## Workflow follow-up

- 等开关和 OBS 控件变更验收后，再评估是否开始本变更。
- 等用户验收本变更后再 archive；本次不执行 archive。
- 在 Node-RED 时间窗口更新 `biliup 直接 v2` flow，并做生产验证。
