#Requires -Version 5.1

<#
.SYNOPSIS
    查询或切换插件总开关 biliup:plugin-enabled。

.DESCRIPTION
    插件总开关控制 OBS handle_stop.py 是否在录制停止时自动入队。
    缺失、1 或其他非停用值表示启用；0、false、off 表示停用。
    关闭插件总开关时，上传端也会把有效上传状态视为停用。
    Redis 配置默认读取脚本目录下的 render.config.psd1。

.EXAMPLE
    .\plugin_switch.ps1

.EXAMPLE
    .\plugin_switch.ps1 -Off

.EXAMPLE
    .\plugin_switch.ps1 -On -DryRun

.EXAMPLE
    .\plugin_switch.ps1 -Status -RedisHost 127.0.0.1 -RedisPort 6380 -RedisDatabase 2
#>
[CmdletBinding(DefaultParameterSetName = 'Status')]
param(
    [Parameter(ParameterSetName = 'On', Mandatory = $true)]
    [switch]$On,

    [Parameter(ParameterSetName = 'Off', Mandatory = $true)]
    [switch]$Off,

    [Parameter(ParameterSetName = 'Status')]
    [switch]$Status,

    [string]$ConfigPath,

    [string]$RedisHost,
    [int]$RedisPort,
    [int]$RedisDatabase,
    [string]$RedisCliPath,

    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'

if ([string]::IsNullOrWhiteSpace($ConfigPath)) {
    $ConfigPath = Join-Path $PSScriptRoot 'render.config.psd1'
}

Import-Module (Join-Path $PSScriptRoot 'PerfectBili.Common\PerfectBili.Common.psd1') -Force

$config = $null
if (Test-Path -LiteralPath $ConfigPath -PathType Leaf) {
    $config = Import-PowerShellDataFile -LiteralPath $ConfigPath
}
elseif (-not $PSBoundParameters.ContainsKey('RedisHost')) {
    throw "Config file not found: $ConfigPath. Copy render.config.example.psd1 to render.config.psd1 and edit it, or pass -RedisHost."
}
else {
    Write-PipelineLog -Level WARN -Message "Config file not found: $ConfigPath; using command-line Redis settings."
}

if (-not $PSBoundParameters.ContainsKey('RedisHost')) {
    if (-not $config -or -not $config.ContainsKey('RedisHost') -or [string]::IsNullOrWhiteSpace([string]$config.RedisHost)) {
        throw "Config key 'RedisHost' is missing or empty."
    }
    $RedisHost = [string]$config.RedisHost
}
if ([string]::IsNullOrWhiteSpace($RedisHost)) {
    throw 'RedisHost cannot be empty.'
}
if ($RedisHost -match '^your[\.-]') {
    throw "Config still contains example RedisHost values. Edit $ConfigPath or pass -RedisHost."
}

if (-not $PSBoundParameters.ContainsKey('RedisPort')) {
    $RedisPort = if ($config -and $config.ContainsKey('RedisPort')) { [int]$config.RedisPort } else { 6379 }
}
if ($RedisPort -lt 1 -or $RedisPort -gt 65535) {
    throw "Invalid RedisPort '$RedisPort'. Expected 1-65535."
}

if (-not $PSBoundParameters.ContainsKey('RedisDatabase')) {
    $RedisDatabase = if ($config -and $config.ContainsKey('RedisDatabase')) { [int]$config.RedisDatabase } else { 0 }
}
if ($RedisDatabase -lt 0 -or $RedisDatabase -gt 15) {
    throw "Invalid RedisDatabase '$RedisDatabase'. Expected 0-15."
}

if (-not $PSBoundParameters.ContainsKey('RedisCliPath')) {
    $RedisCliPath = if ($config -and $config.ContainsKey('RedisCliPath') -and -not [string]::IsNullOrWhiteSpace([string]$config.RedisCliPath)) {
        [string]$config.RedisCliPath
    }
    else {
        'redis-cli'
    }
}

function Write-SwitchValue {
    param(
        [Parameter(Mandatory = $true)]
        $State
    )

    if (-not $State.IsSet) {
        Write-PipelineLog "插件总开关 $($State.Key): 未设置（默认启用）。"
    }
    elseif ($State.Enabled) {
        Write-PipelineLog "插件总开关 $($State.Key): 启用（值: $($State.RawValue)）。"
    }
    else {
        Write-PipelineLog -Level WARN -Message "插件总开关 $($State.Key): 停用（值: $($State.RawValue)）。OBS 不会自动入队，上传端也会视为上传停用。"
    }
}

if ($On.IsPresent) {
    if ($DryRun.IsPresent) {
        Write-PipelineLog 'DRY-RUN: SET biliup:plugin-enabled 1'
        return
    }
    $null = Invoke-RedisCli `
        -RedisHost $RedisHost `
        -RedisPort $RedisPort `
        -RedisDatabase $RedisDatabase `
        -RedisCliPath $RedisCliPath `
        -Arguments @('SET', 'biliup:plugin-enabled', '1')
    Write-PipelineLog '已启用插件自动入队（biliup:plugin-enabled = 1）。OBS 录制停止后会继续自动入队。'
    return
}

if ($Off.IsPresent) {
    if ($DryRun.IsPresent) {
        Write-PipelineLog 'DRY-RUN: SET biliup:plugin-enabled 0'
        return
    }
    $null = Invoke-RedisCli `
        -RedisHost $RedisHost `
        -RedisPort $RedisPort `
        -RedisDatabase $RedisDatabase `
        -RedisCliPath $RedisCliPath `
        -Arguments @('SET', 'biliup:plugin-enabled', '0')
    Write-PipelineLog -Level WARN -Message '已停用插件自动入队（biliup:plugin-enabled = 0）。OBS 仍可录制，手动入队和渲染不受影响；上传端也会视为上传停用。'
    return
}

$state = Get-PluginSwitchState `
    -RedisHost $RedisHost `
    -RedisPort $RedisPort `
    -RedisDatabase $RedisDatabase `
    -RedisCliPath $RedisCliPath
Write-PipelineLog "Redis: $RedisHost`:$RedisPort/$RedisDatabase"
Write-SwitchValue -State $state
