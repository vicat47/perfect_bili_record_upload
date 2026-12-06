# Node-RED 资产纳管

本目录把生产 Node-RED 的非敏感资产纳入仓库，并提供导出、校验、DryRun、按 tab 部署和回滚。

- OpenSpec 变更：`openspec/changes/manage-node-red-assets/`
- 本地部署值：`node_red/deployment.local.json`（gitignore，从不提交）
- 本地密钥：`node_red/secrets.local.json`（gitignore，从不提交）

`deployment.local.json` 保存主机、容器、数据目录和 flow 内使用的私有地址；仓库中的 flow 文件只保留 `__NAS_HOST__`、`__SOURCE_DIR__` 等占位符。复制 `deployment.example.json` 后填入本机值即可。

## 目录

```text
node_red/
  flows/                       按 tab 拆分的 flow（GET /flow/:id 原生对象，含占位符）
  global.json                  config 节点和 subflow（含占位符）
  uibuilder/biliup/src/        /biliup/ 监控页源码
  package.json                 Node-RED palette 清单
  package-lock.json            palette 锁定文件（存在时）
  settings.example.js          settings 模板，不含真实哈希
  deployment.example.json      本地部署值模板
  secrets.example.json         敏感值占位符说明
  manifest.json                tab ID/label/文件、repo/live hash、版本
  scripts/                     PowerShell 入口 + Node 核心
  tests/                       静态校验、secret scan 和 Function 单测
  build/                       合并产物和临时文件，gitignore
  backups/                     部署备份，gitignore
```

`flows/` 和 `global.json` 是仓库源；`build/flows.json` 只是校验/部署产物，不提交。

## 敏感值与部署值

flow 中不能出现真实的微信 ID、Server 酱 URL、Bearer token、内网 IP 或本机路径。导出时这些值会被替换为占位符，真实值只写入：

- `node_red/secrets.local.json`：微信 ID、Server 酱 URL、Bearer token；
- `node_red/deployment.local.json`：NAS 主机、微信 Bot 主机、`SOURCE_DIR`、`biliup` 路径、cookie 路径、SSH/容器信息。

两个文件都已 gitignore。部署/DryRun 前会把占位符还原；仍有未解析占位符时，部署会失败关闭。

不要把 `secrets.local.json`、`deployment.local.json`、`flows_cred.json`、真实 `settings.js`、cookie 或 `.biliup/profiles.json` 提交到仓库。

## 常用命令

从 NAS 导出（需要 Admin 凭据）：

```powershell
.\node_red\scripts\Export-NodeRed.ps1 -Source Api -OnePasswordItem 'op://Private/Node-RED'
```

从本地 `flows.json` 导出（无凭据，适合首次基线）：

```powershell
# 把 NAS 的 flows.json 先拉到本地任意路径，再指定
.\node_red\scripts\Export-NodeRed.ps1 -Source File -FlowFile <本地 flows.json 路径>
```

校验和单测（离线，不碰生产）：

```powershell
.\node_red\scripts\Test-NodeRed.ps1
```

部署前 DryRun（默认只读）：

```powershell
.\node_red\scripts\Deploy-NodeRed.ps1 -OnePasswordItem 'op://Private/Node-RED'
```

显式部署（需要维护窗口和用户确认）：

```powershell
.\node_red\scripts\Deploy-NodeRed.ps1 -OnePasswordItem 'op://Private/Node-RED' -Apply
```

只部署 global config/subflow：

```powershell
.\node_red\scripts\Deploy-NodeRed.ps1 -OnePasswordItem 'op://Private/Node-RED' -Apply -IncludeGlobal -AllowConfigChanges
```

回滚：

```powershell
.\node_red\scripts\Deploy-NodeRed.ps1 -OnePasswordItem 'op://Private/Node-RED' -Apply -Rollback .\node_red\backups\<timestamp>
```

不传 `-OnePasswordItem` 时，脚本会交互式询问用户名和密码；也支持 `NODE_RED_USERNAME` / `NODE_RED_PASSWORD` 环境变量。密码只存在于当前进程内存。

Admin API 的 `/auth/token` 请求必须显式带 `scope=*`；否则 Node-RED 会签发 scope 为空的 token，后续 `GET /flows` 返回 401。`node-red-cli.mjs` 已处理。

## 部署规则

- 默认 `-DryRun`；只有显式 `-Apply` 才写 live。
- Apply 前检查 `biliup:processing:uploading` 和 `biliup append` 进程；上传中不重启、不部署。
- 默认只更新变化的 tab；`global.json` 变化需要 `-IncludeGlobal`，config/subflow 变化还需要 `-AllowConfigChanges`。
- 默认不删除 live 上多余 tab；`-AllowDelete` 目前只做保护性拒绝，删除留给后续变更。
- 部署前把 live flow 备份到 `node_red/backups/<timestamp>/`；失败自动回滚，也可用 `-Rollback` 手动恢复。
- `package.json` 变化不会自动安装；需要 `-InstallDeps` 显式确认。
- 真实 `settings.js` 永不由脚本写入；Apply 前后会校验 hash。

## 测试

`Test-NodeRed.ps1` 运行：

- `node-red-cli.mjs validate`：JSON、ID、wires、tab/subflow、Function 语法、敏感/私有值。
- `node --test node_red/tests`：拆分/合并、redaction/overlay、Function 节点行为、mock Admin API 部署、secret scan。

测试只使用仓库快照和 fixtures，不连接生产 Redis/Node-RED，也不执行真实上传。
