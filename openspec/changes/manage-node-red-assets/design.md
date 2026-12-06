# Design

## Context

参见 `proposal.md` 的 Why。当前约束：

- 生产 Node-RED 运行在 NAS 的 1Panel 容器中（`nodered/node-red:4.1.2`）；具体 host/container 由本地 `node_red/deployment.local.json` 提供，不提交。编辑器/Admin API 使用 `adminAuth`，HTTP 节点和 uibuilder 使用 `httpNodeAuth`。
- 当前生产 flow 是 `biliup 直传 v2`（tab ID 见本地 `node_red/manifest.json`），另有 legacy `biliup`、通知、HA/MQTT 等 tab；共 120 个节点、3 个 contrib 包。
- 仓库没有包管理器、自动化测试或 CI；已有 PowerShell 5.1+ 脚本和 Node 24 可用，1Password CLI 2.41 已安装。
- 用户已确认：仓库为源、Admin API 部署、按 tab 拆分、静态 + 单测 + DryRun、创建本 OpenSpec 变更。

## Goals / Non-Goals

**Goals:**

- 把 Node-RED 的非敏感资产纳入仓库，形成可审查、可复现的基线。
- 用 Admin API 做按 tab 的 DryRun、部署和回滚，不重启容器。
- 在部署前检测 NAS 漂移，在部署后复核 config 节点，默认不删除、不覆盖凭据。
- 用静态校验和 Function 单测覆盖高风险逻辑，测试不依赖生产。
- 让 `node-red` skill 只引用仓库脚本和边界，不再维护第二套 runbook。

**Non-Goals:**

- 不实现 `profile`、`bvidProfiles`、`biliup:plugin-enabled` / `biliup:upload-enabled` 检查；这些是后续独立变更。
- 不管理 `flows_cred.json`、真实 `settings.js`、cookie、`.biliup/profiles.json`。
- 不做 Node-RED 版本升级、插件升级自动化或 UI 重设计。
- 不把本地 Node-RED 集成测试纳入常规测试；API 语义按官方文档实现，用首次 no-op 部署验证。
- 不自动删除 NAS 上仓库没有的 tab。

## Decisions

### 1. 使用 Admin API 原生对象作为拆分格式

- `node_red/flows/<tab-id>-<slug>.json` 保存 `GET /flow/:id` 的原始响应：`{id,label,nodes,configs,subflows}`。
- `node_red/global.json` 保存 `GET /flow/global` 的原始响应：`{id:"global",configs:[],subflows:[]}`。
- `manifest.json` 记录 tab ID、label、文件路径、live hash、Node-RED 版本和导出版本。
- `build/flows.json` 由拆分文件合并生成，作为校验/备份产物，加入 `.gitignore`。

理由：不需要自己定义节点归属格式，dry-run 可以直接对比 API 对象，部署可以直接复用 `PUT` body。

备选：按 `z` 字段自行拆分节点。需要额外处理 config/subflow 归属、重复节点和顺序，容易在合并时丢信息，不采用。

### 2. 仓库为源 + live hash 漂移检测

- 首次导出后，仓库文件是源；`manifest.json` 保存每个 tab/global 的规范化 hash。
- 部署前先 `GET /flow/:id` / `GET /flow/global`，规范化后与 manifest 比较。
- hash 不一致时默认拒绝部署，要求先 `Export` 或显式 `-AcceptRemote`。
- 部署成功后更新 manifest 的 live hash（或提示用户重新 Export 后提交）。

理由：Admin API `PUT /flow/:id` 没有 `rev` 乐观锁，必须自己防覆盖。

### 3. 部署时以 live body 为基底，只替换仓库管理的部分

- 对每个 tab：先 `GET /flow/:id`，保留 live 的 `configs`、`subflows` 以及仓库没有的节点；用仓库的 `nodes` 替换同名节点集合。
- 对 global：默认不部署；只有显式 `-IncludeGlobal` 时才合并并 `PUT /flow/global`。
- 仓库未包含的 live config/subflow 默认保留；需要清理时必须显式 `-Prune`（本变更先不实现自动清理）。
- 默认不删除 tab；需要删除时显式 `-AllowDelete`，并先确认 `DELETE /flow/:id` 可用。

理由：在不做本地 API 语义验证的前提下，这是避免误删 HA/MQTT/Redis config 和 credential 引用的最稳妥方式。

### 4. Admin API 认证使用 `/auth/token` + 1Password CLI

- 通过 `POST /auth/token`（`client_id=node-red-admin`、`grant_type=password`）换短期 bearer token。
- 凭据由 1Password CLI `op read` 在运行时读取；参数只接受 `op://` 引用或交互式输入，不写配置文件。
- token、用户名、密码只存在进程内存；日志和错误信息必须脱敏。
- 默认使用本地 `deployment.local.json` 的 `baseUrl`；HTTPS 反代时启用 TLS 1.2。

理由：用户选择 1Password CLI；避免把密码写入仓库或长期环境变量。

### 5. 敏感值脱敏 + 本地 overlay

- 仓库中的 flow 文件只保存占位符，例如 `__WECHAT_WXID_1__`、`__SERVERCHAN_URL__`、`__AUTH_TOKEN_1__`。
- `node_red/secrets.local.json`（gitignore）保存占位符到真实值的映射；`secrets.example.json` 只保存占位符说明。
- 导出时扫描 `wxid_...`、`https://sctapi.ftqq.com/...`、`Bearer ...` 等模式，按首次出现顺序分配占位符，写入仓库文件并更新本地 secrets 文件。
- 部署/diff 前先把 overlay 应用到仓库 flow；仍有未解析占位符时失败关闭，绝不把占位符 `PUT` 到生产。
- manifest 同时记录 `repoHash`（脱敏文件）和 `liveHash`（实际 live）；漂移检测基于 `liveHash`，部署变更基于 overlay 后的 hash。

理由：当前 flow 内含微信 ID、Server 酱 token 和 Bearer token，直接提交会泄露；用本地 overlay 可以在不改 Node-RED 运行逻辑的前提下保持仓库无敏感值。

备选：把敏感值改为 Node-RED 环境变量并修改 flow；这会改变运行配置和部署方式，超出本次范围。

### 6. PowerShell 入口 + Node 核心

- `node_red/scripts/*.ps1`：参数校验、确认提示、1Password 调用、SSH/SCP、容器命令、退出码。
- `node_red/scripts/node-red-cli.mjs`：JSON 拆分/合并、规范化 hash、静态校验、diff、Admin API 请求、备份。
- 只用 Node 内置模块（`fs`、`path`、`crypto`、`fetch`、`node:test`、`assert`），不新增 npm 依赖。

理由：PowerShell 符合仓库运维习惯；Node 对 JSON 保真、Unicode、深度比较更可靠，也方便单测。

### 7. 静态校验与 Function 单测

- 静态校验：JSON 可解析、ID 唯一、wires 目标存在、`z` 指向已知 tab/subflow、Function 可编译、预期 tab/节点存在、敏感字段扫描。
- 单测：从 flow 文件提取 Function 代码，用 mock 的 `msg`、`flow`、`env`、`node` 执行：
  - `解析任务并生成命令`：合法/非法 filename、bvid、分 P 识别、命令拼装。
  - `处理上传结果`：成功、失败、清理键、失败任务 JSON（并断言当前会丢掉 `profile`）。
  - `处理异常`：异常消息、清理、失败入队。
  - `解析进度`：固定 `/proc`/Redis 样例输出。
- 测试入口 `Test-NodeRed.ps1` 调用 `node --test node_red/tests`，并运行静态校验。

理由：用户选择静态 + 单测 + DryRun；这些测试完全离线，能覆盖最容易改坏的 Function 逻辑。

### 8. 非 flow 资产单独处理

- uibuilder：通过 SCP 覆盖本地 `deployment.local.json` 的 `dataDir/uibuilder/biliup/src`；先备份到 `node_red/backups/<timestamp>/uibuilder/`，不重启 Node-RED。
- palette：对比 `package.json`；变化时默认拒绝，只有 `-InstallDeps` 才执行容器内 `npm install` 并重启。
- `settings.js`：仓库只保留 `settings.example.js`；真实文件永不自动部署。

理由：Admin API 不覆盖这些文件；把它们混进 flow 部署会扩大风险。

### 9. 不改变生产 flow 行为

本变更只搬运资产和增加工具；不新增/删除业务节点，不改 `profile`、`bvidProfiles`、开关检查。部署后的节点集合必须与仓库快照一致，行为变更留给后续 OpenSpec。

## Risks / Trade-offs

- **`PUT /flow/:id` 对 config/credentials 的实际语义未本地验证** → 用 live body 为基底、保留未管理 config、首次 no-op 部署、部署后 GET 复核 config ID、失败自动回滚；残余风险在首次 Apply 时由用户确认。
- **脱敏/overlay 可能与 live 值不同步** → 导出时更新 `secrets.local.json`；部署前 overlay 后仍有占位符就失败关闭；secrets 文件 gitignore。
- **拆分/合并可能重复 config/subflow** → 按 ID 去重，仓库优先；round-trip 测试比较节点集合和内容，不依赖数组顺序。
- **live hash 受 JSON 属性顺序影响** → 使用递归排序 key 的规范化 JSON 计算 hash；node 数组按 ID 排序后比较。
- **Admin API token 过期或 1Password 未解锁** → 失败关闭，不自动重试写入；提示用户重新认证。
- **uibuilder 多文件 SCP 不是原子操作** → 先备份，复制到临时目录后再替换；失败时恢复备份。
- **PowerShell 5.1 JSON 深度/编码问题** → JSON 处理全部放 Node；PowerShell 只传路径和参数。
- **不提交 `build/flows.json` 可能漏看整体 diff** → 校验脚本和 dry-run 输出会打印节点级 diff；需要时本地生成不提交。
- **首次部署风险** → 先 no-op Apply，再真实变更；生产 Apply 只在维护窗口、确认队列空闲后执行。
- **config 节点 ID 变化可能导致 credential 丢失** → 静态校验把 config ID 变化标为高风险；默认阻止，需 `-AllowConfigChanges`。
- **删除 tab 的 API 兼容性** → 默认不删除；删除放到后续小变更验证。

## Migration Plan

1. 阶段 0：创建 OpenSpec、导出只读基线（Admin API 或 SSH 读取 `flows.json` 作为初始快照）、建立 `node_red/` 骨架；不部署。
2. 阶段 1：拆分 global/tab、生成 manifest、跑 round-trip 和静态校验；提交基线。
3. 阶段 2：用 1Password 凭据对 NAS 执行 `Deploy -DryRun`，确认无差异或差异符合预期；不写入。
4. 阶段 3：维护窗口内先做 no-op Apply，复核 config 节点和 `/biliup-progress`；再执行真实变更；失败按备份回滚。
5. 阶段 4：重构 skill 和 AGENTS.md，更新 MEMORY.md；完成最终校验后等待用户接受再归档。

回滚：优先用 `PUT` 恢复部署前 live body；Admin API 不可用时，回退到 SSH 文件恢复 + 容器重启（手工步骤写入 skill）。

## Open Questions

- 1Password 中 Node-RED Admin 条目的 `op://` 路径由用户在首次 DryRun/Apply 时提供，不写入仓库。
- 是否也纳管容器的 `package-lock.json`（建议纳管，若文件存在）。
- 备份保留数量（建议最近 10 次）在实现时确定。
- tab 删除是否在后续小变更实现；本变更默认不删除。
