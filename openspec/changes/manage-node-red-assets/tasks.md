# Tasks

## 1. 基线与仓库骨架

- [x] 1.1 创建 `node_red/` 目录骨架（`flows/`、`uibuilder/biliup/src/`、`scripts/`、`tests/fixtures/`、`build/`、`backups/`），验证目录存在且 `build/`、`backups/` 已被忽略
- [x] 1.2 编写 `node_red/README.md`，说明仓库为源、目录结构、凭据边界和常用命令，验证文档中的命令名与脚本一致
- [x] 1.3 在 `.gitignore` 增加 `node_red/build/`、`node_red/backups/`、`node_red/**/*.local.json`、`node_red/settings.local.js`，用 `git check-ignore` 验证
- [x] 1.4 通过只读 SSH 或 Admin API 导出当前 `flows.json`，脱敏后生成按 tab 的 flow 文件、`global.json` 和 `manifest.json`，验证 6 个 tab、120 个节点、仓库无 `wxid_`/Server 酱 token/Bearer token
- [x] 1.5 导出并纳管 uibuilder `biliup/src`、`package.json`（存在时含 `package-lock.json`）和 `settings.example.js`，验证文件内容不含真实认证哈希或 cookie
- [x] 1.6 在 manifest 记录 tab ID/label/文件、repo/live hash、Node-RED 版本和 palette 版本，验证与 live 只读查询一致
- [x] 1.7 定义敏感值占位符规则和 `secrets.example.json`，验证 `node_red/secrets.local.json` 被 gitignore 且示例文件不含真实值

## 2. 拆分/合并/静态校验

- [x] 2.1 实现 `node-red-cli.mjs export`，支持 API 和本地 `flows.json` 输入，验证每个 tab 生成一个文件、global 生成 `global.json`
- [x] 2.2 实现 `node-red-cli.mjs merge`，从拆分文件和 global 生成 `build/flows.json`，验证节点集合/内容与输入等价
- [x] 2.3 实现递归排序 key 的规范化 JSON hash 和 drift 比较，验证属性顺序变化不改变 hash
- [x] 2.4 实现静态校验（JSON、重复 ID、wires、`z`、Function 语法、预期 tab、敏感字段），验证当前快照通过
- [x] 2.5 添加坏 fixtures（重复 ID、悬空 wire、坏 Function、`credentials`/明文密码），验证每个 fixture 触发对应错误
- [x] 2.6 编写 `Export-NodeRed.ps1` 包装（参数、1Password、退出码），验证认证失败不写仓库文件
- [x] 2.7 更新 `node_red/README.md` 的导出/校验命令，验证按文档命令可执行
- [x] 2.8 实现 redaction/overlay（`wxid_`、Server 酱 URL、Bearer token），验证仓库文件只含占位符、overlay 可还原且未解析占位符会报错

## 3. Function 单测

- [x] 3.1 实现 Function 节点加载器和 mock（`msg`、`flow`、`env`、`node`），验证能定位 `解析任务并生成命令`
- [x] 3.2 测试任务解析：合法 filename/bvid、非法路径/扩展名/BVID、split 识别、命令拼装，验证分支覆盖
- [x] 3.3 测试 `处理上传结果`：成功、失败、清理键、失败任务 JSON，验证断言当前会丢掉 `profile` 的行为
- [x] 3.4 测试 `处理异常`：异常消息、清理键、失败入队，验证输出 payload
- [x] 3.5 测试 `解析进度`：固定 `/proc`/Redis 样例，验证 `active`、`bytes`、`percent`、`queue`、`failed` 字段
- [x] 3.6 编写 `Test-NodeRed.ps1` 运行静态校验和 `node --test`，验证全绿且坏 fixture 返回非零

## 4. Admin API 认证与 DryRun

- [x] 4.1 实现 `/auth/token` 客户端，支持 1Password CLI 和交互式输入，验证错误凭据返回非零且日志不含密码
- [x] 4.2 实现 `GET /flow/:id` / `GET /flow/global` 导出，验证与初始 SSH 快照的节点集合一致（只读）
- [x] 4.3 实现 DryRun diff（tab/global/node），验证无差异、有差异、NAS 漂移三种输出且不写 live
- [x] 4.4 实现 manifest live hash 更新和 `-AcceptRemote` 流程，验证漂移时默认拒绝
- [x] 4.5 编写 `Deploy-NodeRed.ps1 -DryRun` 包装和确认提示，验证未确认时不写 live

## 5. Apply/回滚/非 flow 资产

- [x] 5.1 实现 live 备份到 `node_red/backups/<timestamp>/`，验证备份中无 `credentials`、cookie 或明文密码
- [x] 5.2 实现 no-op Apply（内容不变的 `PUT /flow/:id`），验证 GET 后节点和 config ID 不变
- [x] 5.3 实现 changed-tab Apply（只 PUT 变化的 tab），验证其他 tab 不被重写
- [x] 5.4 实现 `-IncludeGlobal` 的 global 部署（`PUT /flow/global` 先于 tab），验证 config/subflow 更新
- [x] 5.5 实现失败自动回滚和显式 `-Rollback`，用模拟失败验证 live 恢复
- [x] 5.6 实现 uibuilder SCP 部署（备份、临时目录、替换），验证只改 uibuilder 且不重启 Node-RED
- [x] 5.7 实现 package 对比和 `-InstallDeps` 路径，验证未传开关时拒绝安装
- [x] 5.8 验证真实 `settings.js` 永不写入，用 dry-run 和文件 hash 检查
- [x] 5.9 实现 `-AllowConfigChanges` / `-AllowDelete` 保护，验证默认阻止 config 变更和 tab 删除
- [x] 5.10 Apply 拒绝未解析占位符或缺失 `secrets.local.json`，验证不向 live 写入任何内容

## 6. Skill/文档/最终验证

- [x] 6.1 重构 `.opencode/skills/node-red/SKILL.md`，引用 `node_red/scripts`、测试、DryRun/Apply/回滚和凭据来源，验证命令与脚本一致
- [x] 6.2 更新 `AGENTS.md` Node-RED 段，指向新脚本和 skill，验证没有遗留临时 SSH/curl 指令
- [x] 6.3 更新 `MEMORY.md` 的 Node-RED 运维信息和变更记录，验证与实际路径一致
- [x] 6.4 运行 `Test-NodeRed.ps1` 全量离线测试（含 redaction/overlay），验证返回 0
- [x] 6.5 用 1Password 凭据对 NAS 执行 `Deploy-NodeRed.ps1 -DryRun`，验证只读且无差异或差异符合预期
- [x] 6.6 在维护窗口执行 no-op Apply 冒烟（需用户确认），验证 GET、容器日志、`/biliup-progress` 和队列键
- [x] 6.7 更新 `CHANGELOG.md` 或记录无需更新，验证符合仓库的变更记录规则

## Workflow follow-up

- 用户接受后归档变更。
- 归档后验证 `openspec/specs/node-red-asset-management/spec.md` 的 Purpose 和需求存在。
