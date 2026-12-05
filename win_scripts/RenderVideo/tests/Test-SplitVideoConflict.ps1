#Requires -Version 5.1

<#
.SYNOPSIS
    验证 Split-Video 的输出文件冲突策略。

.DESCRIPTION
    生成一个带固定关键帧的临时视频，验证默认 AutoRename、-FailIfExists、
    -Overwrite、-OutputPath 和 Renamed 结果。需要 ffmpeg / ffprobe，不会写入仓库或生产目录。

.EXAMPLE
    .\Test-SplitVideoConflict.ps1
#>
[CmdletBinding()]
param(
    [string]$FFmpegPath = 'ffmpeg',
    [string]$FFprobePath = 'ffprobe'
)

$ErrorActionPreference = 'Stop'

$modulePath = Join-Path (Split-Path -Parent $PSScriptRoot) 'RenderVideo.psd1'
Import-Module $modulePath -Force

function Assert-True {
    param(
        [Parameter(Mandatory = $true)]
        [bool]$Condition,
        [Parameter(Mandatory = $true)]
        [string]$Message
    )

    if (-not $Condition) {
        throw "ASSERT FAILED: $Message"
    }
}

function Assert-Throws {
    param(
        [Parameter(Mandatory = $true)]
        [scriptblock]$Action,
        [Parameter(Mandatory = $true)]
        [string]$Message
    )

    $threw = $false
    try {
        & $Action | Out-Null
    }
    catch {
        $threw = $true
    }
    if (-not $threw) {
        throw "ASSERT FAILED (expected throw): $Message"
    }
}

function Get-LeafNames {
    param(
        [Parameter(Mandatory = $true)]
        $Result
    )

    return @($Result.OutputFiles | ForEach-Object { Split-Path -Path $_.Path -Leaf })
}

function Assert-AllNamesStartWith {
    param(
        [Parameter(Mandatory = $true)]
        [string[]]$Names,
        [Parameter(Mandatory = $true)]
        [string]$Prefix,
        [Parameter(Mandatory = $true)]
        [string]$Message
    )

    $bad = @($Names | Where-Object { -not $_.StartsWith($Prefix, [StringComparison]::Ordinal) })
    if ($bad.Count -gt 0) {
        throw "ASSERT FAILED: $Message. Unexpected names: $($bad -join ', ')"
    }
}

$tempRoot = Join-Path ([IO.Path]::GetTempPath()) ('render-video-conflict-' + [guid]::NewGuid().ToString('N'))
[void](New-Item -ItemType Directory -Path $tempRoot -Force)
try {
    $input = Join-Path $tempRoot 'source.mp4'
    & $FFmpegPath -hide_banner -loglevel error `
        -f lavfi -i 'testsrc=size=320x240:rate=30' `
        -t 8 -c:v libx264 -pix_fmt yuv420p `
        -g 60 -keyint_min 60 -sc_threshold 0 -force_key_frames '0,2,4,6' `
        -y $input
    if ($LASTEXITCODE -ne 0) {
        throw 'Failed to generate the test video with ffmpeg.'
    }

    # -segment_time_delta 让 -c copy 在 2/4/6 秒的关键帧处稳定切分；
    # 这里只验证冲突策略，不改变 Split-Video 的默认 ffmpeg 参数。
    $splitArgs = @{
        InputPath       = $input
        TimePoint       = @(2, 4, 6)
        OutputDirectory = $tempRoot
        ExtraFFmpegArgs = @('-segment_time_delta', '0.5')
        FFmpegPath      = $FFmpegPath
        FFprobePath     = $FFprobePath
        NoProgress      = $true
        LogLevel        = 'error'
    }

    $first = Split-Video @splitArgs
    Assert-True -Condition (-not $first.Renamed) -Message 'first split should not rename'
    Assert-True -Condition ($first.OutputFiles.Count -eq 4) -Message "first split should produce 4 files, got $($first.OutputFiles.Count)"
    $firstNames = Get-LeafNames -Result $first
    Assert-AllNamesStartWith -Names $firstNames -Prefix 'source_split_' -Message 'first split names should use the original base'
    Assert-True -Condition ($firstNames -contains 'source_split_1.mp4') -Message 'first split should produce source_split_1.mp4'

    $second = Split-Video @splitArgs
    Assert-True -Condition $second.Renamed -Message 'second split should auto-rename'
    Assert-True -Condition ($second.OutputFiles.Count -eq 4) -Message 'second split should produce 4 files'
    $secondNames = Get-LeafNames -Result $second
    Assert-AllNamesStartWith -Names $secondNames -Prefix 'source_v2_split_' -Message 'second split names should use the _v2 base'
    Assert-True -Condition (Test-Path -LiteralPath (Join-Path $tempRoot 'source_split_1.mp4')) -Message 'auto-rename must keep the first output set'

    $whatIf = Split-Video @splitArgs -WhatIf
    Assert-True -Condition $whatIf.Renamed -Message 'WhatIf should report the planned rename'
    Assert-True -Condition $whatIf.Skipped -Message 'WhatIf should return a skipped result'
    Assert-True -Condition (-not (Test-Path -LiteralPath (Join-Path $tempRoot 'source_v3_split_1.mp4'))) -Message 'WhatIf must not create files'

    # 只占用 v3 的一个分段，验证整套分段必须同时可用。
    [void](New-Item -ItemType File -Path (Join-Path $tempRoot 'source_v3_split_2.mp4'))
    $third = Split-Video @splitArgs
    Assert-True -Condition $third.Renamed -Message 'partial v3 conflict should still auto-rename'
    $thirdNames = Get-LeafNames -Result $third
    Assert-AllNamesStartWith -Names $thirdNames -Prefix 'source_v4_split_' -Message 'partial v3 conflict should skip to v4'
    Assert-True -Condition (Test-Path -LiteralPath (Join-Path $tempRoot 'source_v3_split_2.mp4')) -Message 'partial v3 file should remain untouched'

    Assert-Throws -Action { Split-Video @splitArgs -FailIfExists } -Message 'FailIfExists should throw when outputs exist'
    Assert-Throws -Action { Split-Video @splitArgs -FailIfExists -DryRun } -Message 'FailIfExists should also throw in DryRun'

    $overwrite = Split-Video @splitArgs -Overwrite
    Assert-True -Condition (-not $overwrite.Renamed) -Message 'Overwrite should not rename'
    $overwriteNames = Get-LeafNames -Result $overwrite
    Assert-AllNamesStartWith -Names $overwriteNames -Prefix 'source_split_' -Message 'Overwrite should use the original base'

    $exact = Join-Path $tempRoot 'exact.mp4'
    $exactArgs = @{
        InputPath    = $input
        TimePoint    = @(2, 6)
        OnlyInner    = $true
        OutputPath   = $exact
        FFmpegPath   = $FFmpegPath
        FFprobePath  = $FFprobePath
        NoProgress   = $true
        LogLevel     = 'error'
    }

    $exactFirst = Split-Video @exactArgs
    Assert-True -Condition (-not $exactFirst.Renamed) -Message 'first OutputPath run should not rename'
    Assert-True -Condition (Test-Path -LiteralPath $exact) -Message 'first OutputPath run should create exact.mp4'
    $exactSecond = Split-Video @exactArgs
    Assert-True -Condition $exactSecond.Renamed -Message 'second OutputPath run should auto-rename'
    Assert-True -Condition (Test-Path -LiteralPath (Join-Path $tempRoot 'exact_v2.mp4')) -Message 'second OutputPath run should create exact_v2.mp4'
    Assert-Throws -Action { Split-Video @exactArgs -FailIfExists } -Message 'OutputPath FailIfExists should throw'
    $exactOverwrite = Split-Video @exactArgs -Overwrite
    Assert-True -Condition (-not $exactOverwrite.Renamed) -Message 'OutputPath Overwrite should not rename'
    Assert-Throws -Action { Split-Video @exactArgs -Overwrite -FailIfExists } -Message 'Overwrite and FailIfExists must be mutually exclusive'

    Write-Host 'Split-Video conflict tests PASS'
}
finally {
    Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
}
