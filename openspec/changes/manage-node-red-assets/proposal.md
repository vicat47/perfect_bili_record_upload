# Proposal

## Why

Node-RED `biliup 直传 v2` 是当前生产上传端，但 flow、uibuilder 页面和 palette 清单只存在于 NAS：仓库没有版本控制、静态校验、可重复部署和回滚手段。每次修改依赖手工 SSH 或编辑器，容易出现 NAS 漂移、覆盖 `flows_cred.json`、在上传进行中重启等问题。

现在需要把 Node-RED 资产纳管到本仓库，并给 agent 一套固定的导出、校验、DryRun、部署、回滚流程；同时把现有 `node-red` skill 改成引用仓库脚本，而不是继续维护一份手写 runbook。

## What Changes

- 新增 `node_red/` 仓库目录，纳管生产 Node-RED 的：
  - 按 tab 拆分的 flow 文件（`GET /flow/:id` 原生对象）；
  - `global.json`（config 节点和 subflow）；
  - uibuilder `biliup` 页面源码；
  - palette 清单（`package.json`）；
  - `settings.example.js` 模板（不含真实认证哈希）。
- 新增导出/合并/校验/部署/回滚工具：
  - 仓库为源；NAS 只读导出，部署时通过 Node-RED Admin API `PUT /flow/:id` / `PUT /flow/global` 按 tab 更新；
  - 默认 `-DryRun`，显式 `-Apply` 才写入；
  - 部署前检测 NAS 漂移，部署后复核 config 节点并支持回滚。
- 新增静态校验和 Function 单测：
  - flow JSON、节点 ID、wires、tab/subflow、Function 语法、敏感字段；
  - `解析任务并生成命令`、`处理上传结果`、`处理异常`、`解析进度` 的行为测试；
  - 不把本地 Node-RED 集成测试纳入常规测试，Admin API 语义按官方文档实现并在首次 no-op 部署时验证。
- 重构 `.opencode/skills/node-red/SKILL.md`，改为引用 `node_red/` 脚本、测试和部署边界；`AGENTS.md` 指向该 skill。
- 不改变生产 flow 的运行逻辑：`profile`、`bvidProfiles`、上传开关仍按现有契约后续单独变更；本次不实现。

## Capabilities

### New Capabilities

- `node-red-asset-management`: Node-RED 资产的仓库结构、按 tab 导出/合并、静态校验、Admin API DryRun/部署/回滚、凭据与漂移保护、测试和 skill 操作边界。

### Modified Capabilities

- 无。

## Impact

- 新增 `node_red/` 目录、PowerShell 入口、Node 核心脚本和测试。
- 更新 `.opencode/skills/node-red/SKILL.md`、`AGENTS.md`、`MEMORY.md`。
- 依赖 Node-RED Admin API（`adminAuth`）、1Password CLI（运行时取凭据）、PowerShell 5.1+、Node.js 内置模块；不新增 npm 依赖。
- 不修改生产 Node-RED flow 行为；不提交 `flows_cred.json`、真实 `settings.js`、cookie 或 `.biliup/profiles.json`。
- 部署只在用户显式 `-Apply` 时执行，默认 DryRun。
