# split-video-conflict-policy Specification

## Purpose

定义 `Split-Video` 在输出文件已存在时的安全冲突策略：默认自动改名且不覆盖旧文件，同时提供显式失败和显式覆盖两种选择。

## Requirements

### Requirement: 默认自动改名

`Split-Video` 在没有指定冲突参数时 SHALL 自动改名，不得覆盖已有输出，也不得因普通命名冲突直接失败。自动改名 MUST 在基名后追加 `_v2`、`_v3` 等后缀，并保留 `_split_n` 结尾。

#### Scenario: 普通拆分遇到同名文件

- **WHEN** 目标 `name_split_1.mp4` 已存在，再次执行同一普通拆分
- **THEN** 所有分段使用 `name_v2_split_n.mp4` 这一整套新基名，旧文件保持不变

#### Scenario: 整套分段都可用

- **WHEN** 自动改名候选基名下的任意一个分段目标已存在
- **THEN** 该候选基名被跳过，继续尝试下一个 `_vN`，直到整套分段名称都可用

### Requirement: 显式失败和显式覆盖

`Split-Video` SHALL 提供 `-FailIfExists` 在目标存在时失败，并 SHALL 提供 `-Overwrite` 显式覆盖。两个参数 MUST NOT 同时使用。

#### Scenario: FailIfExists 遇到已有文件

- **WHEN** 目标输出已存在且传入 `-FailIfExists`
- **THEN** 在启动 ffmpeg 前抛出错误，不生成或覆盖任何文件

#### Scenario: FailIfExists 与 DryRun

- **WHEN** 目标输出已存在，传入 `-FailIfExists` 和 `-DryRun`
- **THEN** 仍然在预览阶段抛出错误

#### Scenario: Overwrite 覆盖已有文件

- **WHEN** 目标输出已存在且传入 `-Overwrite`
- **THEN** 使用原目标文件名覆盖，且结果中的 `Renamed` 为 `false`

#### Scenario: 两个冲突参数同时传入

- **WHEN** 同时传入 `-Overwrite` 和 `-FailIfExists`
- **THEN** 立即抛出错误，不执行 ffmpeg

### Requirement: OutputPath 冲突处理

`Split-Video` 使用 `-OutputPath` 指定唯一输出文件时，SHALL 对完整文件名应用同一冲突策略；自动改名 MUST 生成 `<名称>_v2.<扩展名>` 等候选。

#### Scenario: 唯一输出文件已存在

- **WHEN** `-OutputPath .\exact.mp4` 已存在且未指定冲突参数
- **THEN** 本次输出使用 `exact_v2.mp4`，旧 `exact.mp4` 保持不变

### Requirement: Renamed 结果标记

`Split-Video` 的 DryRun、成功和跳过结果 SHALL 包含 `Renamed` 布尔值，表示本次是否因冲突使用了自动改名。

#### Scenario: 自动改名结果

- **WHEN** 本次执行因冲突使用了 `_v2` 基名
- **THEN** 返回对象的 `Renamed` 为 `true`

#### Scenario: 无冲突或 Overwrite 结果

- **WHEN** 本次执行没有发生自动改名，或使用 `-Overwrite`
- **THEN** 返回对象的 `Renamed` 为 `false`
