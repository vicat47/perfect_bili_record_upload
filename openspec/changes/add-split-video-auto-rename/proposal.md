# Proposal

## Why

`Split-Video` 目前在目标文件已存在时直接报错，重复拆分同一素材需要手动清理或加 `-Overwrite`，容易打断批处理。把默认策略改为安全的自动改名，可以在不覆盖旧文件的前提下直接重跑，同时保留需要“已存在就失败”或“明确覆盖”的场景。

## What Changes

- `Split-Video` 默认冲突策略改为 AutoRename：目标已存在时自动在基名后追加 `_v2`、`_v3` 等后缀。
- 多分段拆分按整套输出文件检查冲突，避免只改名其中一部分；文件名仍以 `_split_n` 结尾，保持 Node-RED 对分段文件的识别。
- `-OutputPath` 指定的唯一输出文件冲突时，同样自动改名为 `<名称>_v2.<扩展名>`。
- 新增 `-FailIfExists`，恢复“目标已存在就报错”的旧行为；`-FailIfExists` 与 `-Overwrite` 互斥。
- `-DryRun` 也检查冲突；`-Overwrite` 继续显式覆盖，不自动改名。
- `Split-Video` 的 DryRun 和成功结果增加 `Renamed` 布尔值。
- 更新 `RenderVideo` 模块版本、README、`CHANGELOG.md` 和相关文档，并补一个轻量冲突策略测试脚本。

## Capabilities

### New Capabilities

- `split-video-conflict-policy`: 定义 `Split-Video` 在输出文件已存在时的默认自动改名、显式失败、显式覆盖和结果标记行为。

### Modified Capabilities

无。

## Impact

- 影响代码：`win_scripts/RenderVideo/RenderVideo.psm1`、`win_scripts/RenderVideo/RenderVideo.psd1`。
- 影响文档：`win_scripts/RenderVideo/README.md`、`docs/render-video-module.md`、`CHANGELOG.md`、`AGENTS.md`。
- 影响测试：新增 `win_scripts/RenderVideo/tests/` 下的冲突策略测试脚本。
- 不影响：ffmpeg 编码/拆分参数、Redis、上传队列、Node-RED flow、`PerfectBili.Common`。
- 默认行为变化：未传冲突参数的调用不再因目标存在而报错，而是生成带 `_v2` 的新文件。
