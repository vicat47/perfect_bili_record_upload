#Requires -Version 5.1

<#
.SYNOPSIS
    运行 Node-RED 资产的离线校验和单元测试。

.DESCRIPTION
    不连接生产 Redis/Node-RED，不执行真实上传。
    校验失败或任一测试失败时返回非零。
#>
[CmdletBinding()]
param(
    [string]$RepoDir
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'NodeRed.Common.ps1')

$repoRoot = if ($RepoDir) { [IO.Path]::GetFullPath($RepoDir) } else { Get-NodeRedRepoRoot }
$node = Resolve-NodeRedNode
$cli = Join-Path $PSScriptRoot 'node-red-cli.mjs'

& $node $cli validate --dir $repoRoot
if ($LASTEXITCODE -ne 0) {
    throw 'Node-RED asset validation failed'
}

$tests = @(Get-ChildItem (Join-Path $repoRoot 'tests') -Filter '*.test.mjs' | ForEach-Object { $_.FullName })
if ($tests.Count -eq 0) {
    throw 'No Node-RED test files found'
}

& $node --test @tests
if ($LASTEXITCODE -ne 0) {
    throw 'Node-RED tests failed'
}

Write-Host 'Node-RED tests passed'
