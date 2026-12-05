# Tasks

## 1. OpenSpec 规划

- [x] 1.1 将 OBS profile 名单改为录制目录下的全局 `profiles.json`，更新 proposal / design / spec / tasks，并用本机 `openspec-cn validate add-obs-plugin-controls --strict` 验证

## 2. OBS 全局配置读取

- [x] 2.1 `handle_stop.py` 从 `<RecFilePath>/.biliup/profiles.json` 读取并校验 UID、显示名和 `defaultProfile`，缺失/损坏时降级
- [x] 2.2 删除 `profile_choices` 手动名单，改为 `(uploader default)` + 配置中的 `显示名 (UID)` 下拉框
- [x] 2.3 增加 `Reload profiles from config` 按钮，保留当前 UID，并把已移除的选择标记为 `not in config`
- [x] 2.4 用 stub 测试覆盖有效配置、重复/非法 UID、缺失/损坏配置、默认 UID 不在列表和队列 JSON

## 3. 文档与示例

- [x] 3.1 更新 `obs_scripts/README.md`，说明 `profiles.json` 路径、格式、手动维护、刷新按钮和失败降级
- [x] 3.2 更新根 `README.md`、`docs/architecture.md`、`docs/node-red-switches.md`、`CHANGELOG.md`，记录全局 profile 配置和上传端读取边界
- [x] 3.3 增加 `docs/profiles.example.json` 示例，并说明 Windows/NAS 路径映射

## 4. 集成验证

- [x] 4.1 运行 `python -m py_compile obs_scripts/handle_stop.py`，并用 stub 测试覆盖 OBS 配置读取和入队行为
- [x] 4.2 解析所有 PowerShell 文件并检查 PowerShell/Markdown/Python 的编码、BOM 和 LF
- [x] 4.3 用本机 `openspec-cn validate add-obs-plugin-controls --strict` 验证，并检查 `git status` 保留用户未提交修改

## Workflow follow-up

- 等用户验收后再 archive 本次 OpenSpec change；本次不执行 archive。
- 用户明确说“部署”时，把 `obs_scripts/handle_stop.py` 复制到 `D:\Documents\Code\python\obsscript` 并重载 OBS 脚本。
- 上传端和 Node-RED 读取同一份 `profiles.json` 属于 `add-upload-profile-and-switch`，等该变更实施。
