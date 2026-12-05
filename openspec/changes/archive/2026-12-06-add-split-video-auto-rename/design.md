# Design

## Context

`Split-Video` 使用 ffmpeg `-c copy` 和 segment/临时文件生成分段。原先在 ffmpeg 启动前检查 `$finalFiles`，存在同名文件就抛错；`-Overwrite` 通过 `-y` 和 `Move-Item -Force` 覆盖。仓库文档和 `AGENTS.md` 已经把“默认自动改名、`-FailIfExists`、`Renamed`”列为在途行为，但模块版本、文档和测试尚未补齐。

## Goals / Non-Goals

**Goals:**

- 默认不覆盖旧文件，也不因普通重跑失败。
- 多分段按整套文件选择一个新基名。
- 保留 `-FailIfExists` 和 `-Overwrite` 两种明确行为。
- 通过 `Renamed` 让调用方知道是否改名。
- 文档、版本和测试与实现一致。

**Non-Goals:**

- 不改变编码、拆分时间点、`-c copy` 或 ffmpeg 参数。
- 不自动删除旧文件，不做文件保留策略。
- 不改变 Node-RED 或上传队列。
- 不实现跨进程文件锁；并发写入仍由 ffmpeg 的 `-n` 失败关闭。

## Decisions

### 1. 默认 AutoRename，而不是默认报错

重跑拆分是常见操作，默认失败会迫使用户手动清理。自动改名保留旧文件，风险更低；需要旧行为的调用显式传 `-FailIfExists`，需要覆盖的显式传 `-Overwrite`。

备选方案：把自动改名做成 `-AutoRename`。这会保持旧默认，但会增加一个仅影响重跑的参数；用户已确认默认 AutoRename。

### 2. 后缀加在基名后

使用 `name_v2_split_1.mp4`，而不是 `name_split_1_v2.mp4`。前者仍以 `_split_n` 结尾，保持现有 Node-RED/上传端对分段文件名的识别；后者可能让下游把它当成普通文件。

### 3. 多分段整套检查

自动改名时先枚举该基名下的全部目标文件；只有整套都不存在才使用该基名。这样可以避免新旧分段混在一起，也避免只改名一部分造成编号错乱。

### 4. 冲突检查放在 ffmpeg 前

在启动 ffmpeg 前完成冲突处理，避免 ffmpeg 卡在 `Overwrite? [y/N]`。即使 `-DryRun` 也执行同样的冲突检查，保证预览结果与实际执行一致。

### 5. Renamed 放在公共结果对象

DryRun、成功和 ShouldProcess 跳过结果都从 `$resultBase` 或同一个成功对象构造，加入 `Renamed` 不会改变现有字段。调用方可以据此决定是否通知或记录新文件名。

### 6. 轻量测试不引入 Pester

新增 PowerShell 测试脚本，使用 ffmpeg 生成带固定关键帧的临时视频，直接调用 `Split-Video` 验证默认改名、`-FailIfExists`、`-Overwrite` 和 `-OutputPath`。不需要 Pester，也不写入仓库外的生产目录。

## Risks / Trade-offs

- **重复运行会积累 `_v2`、`_v3` 文件** → 文档提示可用 `-FailIfExists` 或自行清理；不自动删除用户文件。
- **自动改名最多尝试 9999 个后缀** → 极端情况下抛错，避免无限循环。
- **并发进程可能同时选中同一候选名** → ffmpeg 使用 `-n`，后启动者失败而不是覆盖；不会静默破坏文件。
- **旧脚本依赖“存在即报错”** → 默认行为变化需要在 CHANGELOG/README 明确说明；可用 `-FailIfExists` 恢复。
- **测试依赖 ffmpeg 关键帧** → 测试视频显式强制关键帧，避免 `-c copy` 切点漂移导致假失败。

## Migration Plan

1. 保持现有 `Split-Video` 实现，补齐模块版本 1.5.0、README、CHANGELOG 和 AGENTS 说明。
2. 新增轻量测试脚本并在 PowerShell 5.1/7 下运行。
3. 回滚时恢复旧版 `RenderVideo` 模块；已生成的 `_vN` 文件不会自动删除，需要人工处理。
