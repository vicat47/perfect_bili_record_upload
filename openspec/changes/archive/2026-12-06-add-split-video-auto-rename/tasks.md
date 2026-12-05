# Tasks

## 1. 行为核对

- [x] 1.1 核对 `Split-Video` 默认 AutoRename、`_v2` 基名、多分段整套检查和 `-OutputPath` 唯一文件改名；用测试脚本验证
- [x] 1.2 核对 `-FailIfExists`、`-Overwrite`、两者互斥和 `-DryRun` 冲突检查；用测试脚本验证
- [x] 1.3 核对 DryRun、成功和 ShouldProcess 跳过结果的 `Renamed` 字段；用测试脚本断言

## 2. 版本与文档

- [x] 2.1 将 `RenderVideo` 模块版本提升到 1.5.0，并验证 `Test-ModuleManifest` / Import-Module 通过
- [x] 2.2 更新 `win_scripts/RenderVideo/README.md`，说明 AutoRename 默认、命名格式、`-FailIfExists`、`-Overwrite`、`Renamed` 和示例
- [x] 2.3 更新 `docs/render-video-module.md`、`CHANGELOG.md` 和 `AGENTS.md` 中过时的冲突说明

## 3. 轻量测试

- [x] 3.1 新增 PowerShell 冲突策略测试脚本，生成带固定关键帧的临时视频并覆盖默认改名、失败、覆盖和 OutputPath 场景
- [x] 3.2 在 PowerShell 5.1 和 7 下运行测试脚本，确认全部通过
- [x] 3.3 运行 PowerShell Parser 检查所有 `.ps1/.psm1`，并确认 `.ps1/.psm1/.psd1` 为 UTF-8 BOM + LF

## 4. 集成验证

- [x] 4.1 运行 `openspec-cn validate add-split-video-auto-rename --strict`
- [x] 4.2 检查 `git status`，确认未修改 `win_scripts/RenderVideo/RenderVideo.psm1` 之外的无关文件，未触碰 `PerfectBili.Common`、队列或 Node-RED
- [x] 4.3 用 `Split-Video -DryRun` 或测试脚本确认失败时不会启动 ffmpeg、覆盖时不会产生 `_vN` 文件

## Workflow follow-up

- 等用户验收后再 archive 本次 OpenSpec change。
- 用户明确要求提交/推送时，再把模块、文档和测试一起提交，排除其他未提交改动。
