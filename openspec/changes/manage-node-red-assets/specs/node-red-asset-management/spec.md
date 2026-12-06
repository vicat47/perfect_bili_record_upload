# Spec Delta

## Purpose

让 Node-RED 的 flow、uibuilder、palette 和配置模板以仓库为源进行版本管理，并提供可审计的导出、校验、DryRun、按 tab 部署和回滚能力，避免 NAS 漂移和凭据误覆盖。

## ADDED Requirements

### Requirement: 仓库纳管 Node-RED 资产

仓库 SHALL 在 `node_red/` 下保存按 tab 拆分的 flow 文件、global config/subflow、uibuilder 源码、palette 清单、settings 示例和 manifest；MUST NOT 保存凭据、cookie 或真实认证哈希。

#### Scenario: 导出后形成仓库结构
- **WHEN** 执行导出
- **THEN** 每个 tab 生成一个 flow 文件，global 生成 `global.json`，并更新 manifest

#### Scenario: 仓库不含明文凭据
- **WHEN** 扫描 `node_red/`
- **THEN** 不存在 `flows_cred.json`、cookie、明文密码或真实 `settings.js` 认证哈希

### Requirement: 从 live 实例导出

导出命令 SHALL 通过 Node-RED Admin API 读取 live flow，按 tab 写入文件，并在 manifest 记录 tab ID、label、文件路径和 live hash。

#### Scenario: 导出记录 manifest
- **WHEN** 导出成功
- **THEN** manifest 包含每个 tab 的 ID、label、文件路径和 live hash

#### Scenario: 认证失败不写文件
- **WHEN** Admin API 认证失败
- **THEN** 命令返回非零，且不修改仓库中的 flow 文件

### Requirement: 按 tab 拆分与合并保真

合并命令 SHALL 从拆分文件和 global 重建完整 flow；节点 ID、类型、属性、wires、configs 和 subflows MUST 保持等价。

#### Scenario: 拆分后合并可还原
- **WHEN** 对 live flow 执行先拆分再合并
- **THEN** 合并结果的节点集合、节点内容和连接关系与 live 等价

#### Scenario: 重复 ID 或悬空连接被拒绝
- **WHEN** 拆分文件中存在重复节点 ID 或指向不存在节点的 wires
- **THEN** 合并或校验失败并报告具体节点

### Requirement: 静态校验

校验命令 SHALL 拒绝非法 JSON、重复节点 ID、悬空 wires、未知 tab/subflow、Function 语法错误、缺失预期 tab 和敏感字段。

#### Scenario: 当前快照通过校验
- **WHEN** 对仓库中的当前快照执行校验
- **THEN** 命令返回 0，并报告节点数量

#### Scenario: 非法 Function 语法失败
- **WHEN** 某个 Function 节点的 `func` 不是合法 JavaScript
- **THEN** 校验返回非零并指出节点 ID

#### Scenario: 敏感字段失败
- **WHEN** flow 文件中出现 `credentials`、明文 `password` 或 cookie 内容
- **THEN** 校验返回非零，且不生成部署产物

### Requirement: Function 节点行为测试

测试 SHALL 覆盖任务解析/命令生成、成功/失败处理、异常处理和进度解析，且 MUST 不依赖生产 Redis、NAS 或外网。

#### Scenario: 任务解析覆盖合法与非法输入
- **WHEN** 运行 Function 单测
- **THEN** 合法的 filename/bvid 生成预期命令，非法路径、扩展名或 BVID 被拒绝

#### Scenario: 失败处理保留任务信息
- **WHEN** 上传退出码非 0 或触发异常
- **THEN** 测试验证清理 `biliup:processing:uploading`、推入失败任务并发送通知

#### Scenario: 进度解析使用样例输入
- **WHEN** 使用固定的 `/proc`/Redis 输出样例
- **THEN** 解析结果包含预期的 active、bytes、percent、queue 和 failed 字段

### Requirement: DryRun 差异报告

DryRun SHALL 读取 live 状态，报告新增、删除、修改的 tab、global 和节点，且 MUST NOT 写入 live 实例。

#### Scenario: 无差异时不写
- **WHEN** 仓库与 live 一致且执行 DryRun
- **THEN** 报告无差异，且 live flow 的 revision/hash 不变

#### Scenario: 差异可定位到节点
- **WHEN** 某个 tab 的节点属性发生变化
- **THEN** 报告该 tab、节点 ID 和变化的属性类别

### Requirement: Admin API 部署

Apply SHALL 在显式确认后通过 Node-RED Admin API 部署；凭据 MUST 运行时获取且不落盘；global/config/subflow MUST 先于 tab 部署；默认 MUST NOT 删除 live 上多余 tab；MUST 保留仓库未管理的 live config 和 subflow。

#### Scenario: 无变更的 no-op 部署
- **WHEN** 对未变化的 flow 执行首次 Apply
- **THEN** 部署成功，live 节点内容不变，用于验证 API 通路

#### Scenario: 只更新变化的 tab
- **WHEN** 只有一个 tab 的文件发生变化
- **THEN** 只对该 tab 执行部署，其他 tab 不被重写

#### Scenario: NAS 漂移时拒绝覆盖
- **WHEN** live hash 与 manifest 记录不一致且未显式接受漂移
- **THEN** Apply 返回非零并提示先导出或确认接受

#### Scenario: 保留未管理的 config
- **WHEN** 仓库未包含某个 live config 节点
- **THEN** 部署后该 config 节点仍然存在

#### Scenario: 默认不删除 tab
- **WHEN** live 上存在仓库没有的 tab 且未传删除开关
- **THEN** Apply 不删除该 tab，并在 DryRun 中提示

### Requirement: 部署回滚

部署前 SHALL 保存 live payload；任一 tab 部署失败 MUST 恢复已保存的 live payload；系统 SHALL 提供显式回滚命令。

#### Scenario: 失败自动回滚
- **WHEN** 部署过程中某个 tab 返回错误
- **THEN** 已部署的 tab 恢复为部署前的 live 内容，命令返回非零

#### Scenario: 手动回滚
- **WHEN** 用户对一次成功部署执行回滚
- **THEN** 所有涉及的 tab 和 global 恢复为备份内容

### Requirement: 凭据与敏感信息边界

系统 MUST NOT 读取、写入或提交 `flows_cred.json`、真实 `settings.js`、cookie、profiles 或明文密码；敏感字段 MUST 在导出或校验时拒绝或脱敏。

#### Scenario: 凭据运行时获取
- **WHEN** 执行需要认证的导出或部署
- **THEN** 凭据从 1Password CLI 交互式获取，且不写入仓库、日志或备份

#### Scenario: 备份不含凭据
- **WHEN** 部署前保存 live payload
- **THEN** 备份中没有 `credentials`、cookie 或明文密码字段

### Requirement: 敏感值脱敏与本地覆盖

仓库中的 flow MUST 用占位符替代微信 ID、Server 酱 URL、Bearer token 等敏感值；真实值 MUST 只保存在 gitignore 的本地 secrets 文件中，并在部署前通过 overlay 还原。

#### Scenario: 导出不泄露敏感值
- **WHEN** 从 live 导出包含 `wxid_...`、Server 酱 URL 或 Bearer token 的 flow
- **THEN** 仓库文件包含占位符，真实值只写入本地 secrets 文件，且 `git check-ignore` 确认该文件被忽略

#### Scenario: 部署前还原
- **WHEN** 执行 DryRun 或 Apply
- **THEN** 仓库 flow 先应用本地 secrets overlay，再与 live 比较或部署

#### Scenario: 未解析占位符时失败关闭
- **WHEN** 仓库 flow 仍含未解析占位符或本地 secrets 文件缺失
- **THEN** Apply 返回非零且不向 live 写入任何内容

### Requirement: 非 flow 资产与依赖

uibuilder 源码 SHALL 可单独部署；palette 变更 MUST 需要显式 `-InstallDeps`；真实 `settings.js` MUST NOT 自动部署。

#### Scenario: uibuilder 单独部署
- **WHEN** 只修改 uibuilder 源文件
- **THEN** 部署命令只更新 uibuilder 目录，不重启 Node-RED

#### Scenario: 依赖变更需显式开关
- **WHEN** `package.json` 发生变化但未传 `-InstallDeps`
- **THEN** 命令拒绝自动安装并提示需要显式确认

#### Scenario: settings 不自动覆盖
- **WHEN** 执行任何部署
- **THEN** 真实 `settings.js` 不会被写入或替换

### Requirement: Skill 与操作边界

`node-red` skill SHALL 引用仓库脚本和测试，说明 DryRun 默认、凭据来源、部署和回滚；生产 Apply MUST 要求显式确认和空闲检查。

#### Scenario: skill 提供仓库命令
- **WHEN** 加载 `node-red` skill
- **THEN** 其中列出的命令指向 `node_red/` 脚本，而不是临时 SSH/curl 步骤

#### Scenario: 未确认时拒绝生产写入
- **WHEN** agent 未获得显式 Apply 确认或上传仍在进行
- **THEN** skill 要求停止，不执行写入

### Requirement: 不改变生产 flow 行为

本变更 MUST NOT 引入 `profile`、`bvidProfiles` 或上传开关逻辑；部署后的 flow 节点集合 MUST 与仓库快照一致。

#### Scenario: 部署节点与仓库一致
- **WHEN** 完成一次部署
- **THEN** live 节点集合与仓库快照合并结果一致，没有新增业务逻辑

#### Scenario: 行为变更留在后续变更
- **WHEN** 需要实现 profile 或开关检查
- **THEN** 必须通过单独的 OpenSpec 变更，不在本变更中修改 flow 逻辑
