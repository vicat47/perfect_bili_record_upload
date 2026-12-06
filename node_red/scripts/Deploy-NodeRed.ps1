#Requires -Version 5.1

<#
.SYNOPSIS
    DryRun、部署或回滚 Node-RED flow 资产。

.DESCRIPTION
    默认只做 DryRun。写入必须显式传 -Apply。
    - flows 通过 Node-RED Admin API 按 tab 部署。
    - uibuilder 源码通过 SCP 部署，不重启 Node-RED。
    - package.json 变化默认拒绝，显式 -InstallDeps 才安装并重启。
    - 真实 settings.js 永不写入。
#>
[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'High')]
param(
    [string]$BaseUrl,

    [string]$OnePasswordItem,

    [string]$Username,

    [switch]$Apply,

    [switch]$DryRun,

    [switch]$IncludeGlobal,

    [switch]$AllowConfigChanges,

    [switch]$AllowDelete,

    [switch]$AcceptRemote,

    [switch]$InstallDeps,

    [switch]$SkipUibuilder,

    [switch]$SkipPackage,

    [string]$Rollback,

    [string]$RepoDir,

    [string]$SshHost,

    [string]$Container,

    [string]$RedisContainer,

    [string]$DataDir
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'NodeRed.Common.ps1')

if ($Apply -and $DryRun) {
    throw 'Use either -Apply or -DryRun, not both'
}
$write = [bool]$Apply
$repoRoot = if ($RepoDir) { [IO.Path]::GetFullPath($RepoDir) } else { Get-NodeRedRepoRoot }
$deployment = Get-NodeRedDeployment -RepoRoot $repoRoot
$BaseUrl = Resolve-NodeRedSetting -Deployment $deployment -Name 'baseUrl' -Value $BaseUrl
$SshHost = Resolve-NodeRedSetting -Deployment $deployment -Name 'sshHost' -Value $SshHost
$Container = Resolve-NodeRedSetting -Deployment $deployment -Name 'container' -Value $Container
$RedisContainer = Resolve-NodeRedSetting -Deployment $deployment -Name 'redisContainer' -Value $RedisContainer
$DataDir = Resolve-NodeRedSetting -Deployment $deployment -Name 'dataDir' -Value $DataDir
$credential = Get-NodeRedCredential -OnePasswordItem $OnePasswordItem -Username $Username

if ($Rollback) {
    if (-not $write) { throw '-Rollback requires -Apply' }
    Assert-NodeRedIdle -SshHost $SshHost -Container $Container -RedisContainer $RedisContainer
    if (-not $PSCmdlet.ShouldProcess($BaseUrl, "Rollback Node-RED from $Rollback")) { return }
    $backupPath = [IO.Path]::GetFullPath($Rollback)
    Invoke-NodeRedCli -Credential $credential -Arguments @(
        'rollback', '--dir', $repoRoot, '--base-url', $BaseUrl, '--backup', $backupPath
    )
    return
}

$cliArgs = @('deploy', '--dir', $repoRoot, '--base-url', $BaseUrl)
if (-not $write) { $cliArgs += '--dry-run' }
else { $cliArgs += '--apply' }
if ($IncludeGlobal) { $cliArgs += '--include-global' }
if ($AllowConfigChanges) { $cliArgs += '--allow-config-changes' }
if ($AllowDelete) { $cliArgs += '--allow-delete' }
if ($AcceptRemote) { $cliArgs += '--accept-remote' }

if (-not $write) {
    Invoke-NodeRedCli -Credential $credential -Arguments $cliArgs
    if (-not $SkipPackage) {
        $diffs = Compare-NodeRedPackage -RepoRoot $repoRoot -SshHost $SshHost -Container $Container
        if ($diffs.Count -gt 0) {
            Write-Host 'package.json differs (DryRun; -InstallDeps required to apply):'
            $diffs | ForEach-Object { Write-Host "  - $_" }
        }
    }
    return
}

Assert-NodeRedIdle -SshHost $SshHost -Container $Container -RedisContainer $RedisContainer
$settingsHashBefore = Get-NodeRedSettingsHash -SshHost $SshHost -Container $Container

if (-not $SkipPackage) {
    $diffs = Compare-NodeRedPackage -RepoRoot $repoRoot -SshHost $SshHost -Container $Container
    if ($diffs.Count -gt 0) {
        if (-not $InstallDeps) {
            throw "package.json differs; rerun with -InstallDeps after reviewing:`n$($diffs -join "`n")"
        }
        if (-not $PSCmdlet.ShouldProcess($Container, 'Install Node-RED palette dependencies and restart')) { return }
        Install-NodeRedDeps -SshHost $SshHost -Container $Container
    }
}

if (-not $PSCmdlet.ShouldProcess($BaseUrl, 'Deploy changed Node-RED flows')) {
    $settingsHashAfter = Get-NodeRedSettingsHash -SshHost $SshHost -Container $Container
    if ($settingsHashAfter -ne $settingsHashBefore) {
        throw 'settings.js hash changed during WhatIf/dry-run; this script must never write settings.js'
    }
    return
}
Invoke-NodeRedCli -Credential $credential -Arguments $cliArgs

if (-not $SkipUibuilder) {
    Deploy-NodeRedUibuilder -RepoRoot $repoRoot -DataDir $DataDir -SshHost $SshHost
}

$settingsHashAfter = Get-NodeRedSettingsHash -SshHost $SshHost -Container $Container
if ($settingsHashAfter -ne $settingsHashBefore) {
    throw 'settings.js hash changed during deploy; this script must never write settings.js'
}

Write-Host 'Node-RED deploy completed'
