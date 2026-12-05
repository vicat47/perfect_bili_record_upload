# Tasks

## 1. i18n 基础

- [x] 1.1 在 `handle_stop.py` 增加 `zh-CN` / `en-US` 翻译字典和 `translate()` 查询函数，缺失键回退英文；用 stub 断言中英文键值
- [x] 1.2 增加 `obs_get_locale()` 语言解析：`zh-*` 映射中文、其他值或异常回退英文；用 stub 覆盖三种情况

## 2. OBS 配置页

- [x] 2.1 把 BVID、自动入队、上传账号、重新加载、Redis host/port/database 标签改为翻译文案；用 stub 断言配置项 name 不变、标签随语言变化
- [x] 2.2 把 `(uploader default)`、带名称默认账号和“不在配置中”动态下拉项改为翻译文案；用 stub 断言保存值仍是 UID/空字符串
- [x] 2.3 在 `script_load`、`script_update`、`script_properties` 解析当前语言并刷新上传账号下拉框；用 stub 验证语言变化后标签和下拉项更新

## 3. 测试

- [x] 3.1 扩展 OBS stub 的 `obs_get_locale`、属性描述和下拉框记录能力，保留现有绑定测试；运行 `python obs_scripts/tests/test_handle_stop_stub.py -v` 全部通过
- [x] 3.2 运行 `python -m py_compile obs_scripts/handle_stop.py`，并检查 Python 文件 UTF-8 无 BOM + LF

## 4. 文档

- [x] 4.1 更新 `obs_scripts/README.md`，说明自动跟随 OBS 语言、支持的语言、切换语言后重开属性页或重载脚本
- [x] 4.2 更新 `MEMORY.md`、`CHANGELOG.md` 和必要的 `docs/architecture.md`，记录 i18n 行为且不夸大为已部署

## 5. 集成验证

- [x] 5.1 运行 `openspec-cn validate add-obs-config-i18n --strict`，检查 `git status`，确认未修改 `win_scripts/RenderVideo/RenderVideo.psm1`
- [x] 5.2 检查配置页相关 stub 场景覆盖中文、英文、未知 locale 回退和队列 JSON 不变

## Workflow follow-up

- 等用户验收后再 archive 本次 OpenSpec change。
- 用户明确说“部署”时，把更新后的 `handle_stop.py` 复制到 `D:\Documents\Code\python\obsscript` 并重载 OBS。
- 当前只支持简体中文和英文；后续如需繁体中文，单独增加 `zh-TW` 词典。
