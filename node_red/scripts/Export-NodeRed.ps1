#Requires -Version 5.1

<#
.SYNOPSIS
    从 NAS 或本地 flows.json 导出 Node-RED 资产。

.DESCRIPTION
    -Source Api 使用 Node-RED Admin API，需要 1Password CLI 或交互式凭据。
    -Source File 从本地 flows.json 拆分，不需要凭据。
    敏感值会写入 node_red/secrets.local.json（gitignore），仓库文件只保留占位符。
#>
[CmdletBinding()]
param(
    [ValidateSet('Api', 'File')]
    [string]$Source = 'Api',

    [string]$BaseUrl,

    [string]$FlowFile,

    [string]$OnePasswordItem,

    [string]$Username,

    [string]$OutDir,

    [string]$NodeRedVersion = '4.1.2',

    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'NodeRed.Common.ps1')

$repoRoot = if ($OutDir) { [IO.Path]::GetFullPath($OutDir) } else { Get-NodeRedRepoRoot }
$deployment = Get-NodeRedDeployment -RepoRoot $repoRoot
if ($Source -eq 'Api') {
    $BaseUrl = Resolve-NodeRedSetting -Deployment $deployment -Name 'baseUrl' -Value $BaseUrl
}
$cliArgs = @('export', '--dir', $repoRoot, '--node-red-version', $NodeRedVersion)
if ($DryRun) { $cliArgs += '--dry-run' }

if ($Source -eq 'File') {
    if ([string]::IsNullOrWhiteSpace($FlowFile)) {
        throw '-FlowFile is required when -Source File'
    }
    $flowPath = [IO.Path]::GetFullPath($FlowFile)
    if (-not (Test-Path $flowPath)) { throw "flows file not found: $flowPath" }
    $cliArgs += @('--from-file', $flowPath)
    Invoke-NodeRedCli -Arguments $cliArgs
    return
}

$credential = Get-NodeRedCredential -OnePasswordItem $OnePasswordItem -Username $Username
$cliArgs += @('--from-api', '--base-url', $BaseUrl)
Invoke-NodeRedCli -Arguments $cliArgs -Credential $credential
