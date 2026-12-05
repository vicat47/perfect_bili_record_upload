# Design

## Context

OBS 配置页标签由 `script_properties()` 直接传入英文字符串，当前脚本没有语言层。OBS Python 脚本无法像原生插件一样注册 `data/locale/*.ini`，但已安装的 OBS 31 脚本 API 暴露了 `obs_get_locale()`，可以读取当前界面语言；`obs_frontend_get_locale_string()` 只适合查询 OBS 自带文案，不适合自定义标签。

用户已确认只做“自动跟随 OBS”，不增加语言选择属性。

## Goals / Non-Goals

**Goals:**

- 根据 `obs_get_locale()` 自动选择简体中文或英文。
- 翻译配置页静态标签和上传账号下拉框动态文案。
- 不新增设置项，不改变队列、Redis 键和 BVID/profile 绑定。
- 用 stub 测试锁定中英文标签和回退行为。

**Non-Goals:**

- 不增加手动语言选择属性。
- 不翻译 OBS 日志、通知或 Redis 内容。
- 不增加繁体中文、其他语言或 OBS 原生 locale 文件。
- 不修改 Node-RED、PowerShell 模块或上传端行为。

## Decisions

### 1. 使用 `obs_get_locale()` 自动检测

脚本调用 `obs_get_locale()`，把 `zh-*` 映射到 `zh-CN`，其他值回退 `en-US`。这样不需要用户配置，也不需要维护 OBS 原生 locale 文件。

备选方案：

- 手动语言下拉框：可覆盖自动检测，但用户已明确不需要，且会增加一个持久化设置。
- `obs_frontend_get_locale_string()`：只能查 OBS 已注册的翻译键，无法翻译脚本自定义标签。

### 2. 集中式翻译表

在 `handle_stop.py` 内维护 `TRANSLATIONS` 字典，键包括配置项标签和动态下拉文案；`translate()` 统一查表并在缺失时回退英文。这样新增标签只需增加键，避免散落的 `if language == ...`。

### 3. 语言解析时机

在 `script_load`、`script_update` 和 `script_properties` 中解析当前语言。`script_properties` 重建属性时使用最新语言；`script_update` 发现语言变化时更新全局语言并重新填充上传账号下拉框。OBS 切换界面语言后如果属性页没有立即刷新，重新打开脚本属性或重载脚本即可。

### 4. 不持久化语言设置

语言完全由 OBS 当前 locale 推导，不写入 OBS 设置，也不进入队列 JSON。已有脚本设置和队列任务不需要迁移。

### 5. 测试替身扩展

OBS stub 测试增加 `obs_get_locale`、属性描述和下拉框记录能力，分别验证中文、英文、未知 locale 回退，以及动态账号标签翻译；测试不依赖真实 OBS UI。

## Risks / Trade-offs

- **OBS locale 值不在预期范围** → 统一回退英文，测试覆盖未知值。
- **OBS 切语言后已打开的属性页不自动刷新** → 文档说明重新打开脚本属性或重载脚本；不影响队列行为。
- **以后新增属性忘记翻译** → 翻译键集中在字典中，测试覆盖当前全部标签。
- **繁体中文用户看到简体中文** → 当前按 `zh-*` 统一使用简体中文；后续可单独增加 `zh-TW` 词典，不影响本设计。

## Migration Plan

1. 更新 `handle_stop.py` 和 stub 测试。
2. 复制脚本到 OBS 实际加载目录并重载，配置页按当前 OBS 语言显示。
3. 回滚时恢复旧版 `handle_stop.py`；无数据迁移，队列和设置不受影响。
