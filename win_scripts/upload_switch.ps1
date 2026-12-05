#Requires -Version 5.1

<#
.SYNOPSIS
    查询或切换上传总开关 biliup:upload-enabled。

.DESCRIPTION
    上传总开关控制上传端是否消费任务。缺失、1 或其他非停用值表示启用；
    0、false、off 表示停用。插件总开关 biliup:plugin-enabled 关闭时，
    即使上传开关为 1，有效上传状态仍为停用。
    Redis 配置默认读取脚本目录下的 render.config.psd1。

.EXAMPLE
    .\upload_switch.ps1

.EXAMPLE
    .\upload_switch.ps1 -Off

.EXAMPLE
    .\upload_switch.ps1 -On -DryRun

.EXAMPLE
    .\upload_switch.ps1 -Status -RedisHost 127.0.0.1 -RedisPort 6380 -RedisDatabase 2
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

function Format-SwitchValue {
    param(
        [Parameter(Mandatory = $true)]
        $State
    )

    if (-not $State.IsSet) {
        return '未设置（默认启用）'
    }
    if ($State.Enabled) {
        return "启用（值: $($State.RawValue)）"
    }
    return "停用（值: $($State.RawValue)）"
}

function Write-SwitchStatus {
    param(
        [Parameter(Mandatory = $true)]
        $State
    )

    Write-PipelineLog "Redis: $RedisHost`:$RedisPort/$RedisDatabase"
    Write-PipelineLog "插件总开关 $($State.PluginKey): $(Format-SwitchValue -State ([pscustomobject]@{ IsSet = $State.PluginIsSet; Enabled = $State.PluginEnabled; RawValue = $State.PluginRawValue }))"
    Write-PipelineLog "上传开关 $($State.UploadKey): $(Format-SwitchValue -State ([pscustomobject]@{ IsSet = $State.UploadIsSet; Enabled = $State.UploadEnabled; RawValue = $State.UploadRawValue }))"

    if ($State.Enabled) {
        Write-PipelineLog '有效上传: 启用。上传端可以消费任务。'
    }
    elseif (-not $State.PluginEnabled) {
        Write-PipelineLog -Level WARN -Message '有效上传: 停用（插件总开关 biliup:plugin-enabled 关闭）。上传端不会消费任务。'
    }
    else {
        Write-PipelineLog -Level WARN -Message '有效上传: 停用（上传开关 biliup:upload-enabled 关闭）。录制、手动入队和渲染不受影响。'
    }
}

if ($On.IsPresent) {
    if ($DryRun.IsPresent) {
        Write-PipelineLog 'DRY-RUN: SET biliup:upload-enabled 1'
        return
    }
    $null = Invoke-RedisCli `
        -RedisHost $RedisHost `
        -RedisPort $RedisPort `
        -RedisDatabase $RedisDatabase `
        -RedisCliPath $RedisCliPath `
        -Arguments @('SET', 'biliup:upload-enabled', '1')
    Write-PipelineLog '已启用上传开关（biliup:upload-enabled = 1）。'

    try {
        $plugin = Get-PluginSwitchState `
            -RedisHost $RedisHost `
            -RedisPort $RedisPort `
            -RedisDatabase $RedisDatabase `
            -RedisCliPath $RedisCliPath
        if ($plugin.Enabled) {
            Write-PipelineLog '当前有效上传: 启用。'
        }
        else {
            Write-PipelineLog -Level WARN -Message '插件总开关 biliup:plugin-enabled 仍为停用，当前有效上传仍停用。请先执行 plugin_switch.ps1 -On。'
        }
    }
    catch {
        Write-PipelineLog -Level WARN -Message "无法读取插件总开关，无法确认有效上传状态: $($_.Exception.Message)"
    }
    return
}

if ($Off.IsPresent) {
    if ($DryRun.IsPresent) {
        Write-PipelineLog 'DRY-RUN: SET biliup:upload-enabled 0'
        return
    }
    $null = Invoke-RedisCli `
        -RedisHost $RedisHost `
        -RedisPort $RedisPort `
        -RedisDatabase $RedisDatabase `
        -RedisCliPath $RedisCliPath `
        -Arguments @('SET', 'biliup:upload-enabled', '0')
    Write-PipelineLog -Level WARN -Message '已停用上传（biliup:upload-enabled = 0）。录制、手动入队和渲染不受影响，任务会在队列中累积。'
    return
}

$state = Get-UploadSwitchState `
    -RedisHost $RedisHost `
    -RedisPort $RedisPort `
    -RedisDatabase $RedisDatabase `
    -RedisCliPath $RedisCliPath
Write-SwitchStatus -State $state
