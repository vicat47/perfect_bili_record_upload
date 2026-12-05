#Requires -Version 5.1

function Write-PipelineLog {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true, Position = 0, ValueFromPipeline = $true)]
        [string]$Message,

        [ValidateSet('INFO', 'WARN', 'ERROR')]
        [string]$Level = 'INFO'
    )

    process {
        $timestamp = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
        $line = "[$timestamp] [$Level] $Message"
        switch ($Level) {
            'ERROR' { Write-Host $line -ForegroundColor Red }
            'WARN' { Write-Host $line -ForegroundColor Yellow }
            default { Write-Host $line }
        }
    }
}

function Send-WechatMessage {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true, Position = 0, ValueFromPipeline = $true)]
        [string]$Content,

        [Parameter(Mandatory = $true)]
        [string]$NotifyUrl,

        [Parameter(Mandatory = $true)]
        [string]$SendTarget,

        [Parameter(Mandatory = $false)]
        $Auth
    )

    process {
        $body = @{
            target  = $SendTarget
            content = $Content
        }
        $json = $body | ConvertTo-Json -Compress
        $bodyBytes = [Text.Encoding]::UTF8.GetBytes($json)

        $request = @{
            Uri         = $NotifyUrl
            Method      = 'Post'
            ContentType = 'application/json; charset=utf-8'
            Body        = $bodyBytes
            TimeoutSec  = 15
        }

        if ($PSVersionTable.PSVersion.Major -lt 6) {
            $request.UseBasicParsing = $true
        }

        if ($Auth) {
            switch ($Auth.Type) {
                'basic' {
                    $pair = "$($Auth.Username):$($Auth.Password)"
                    $token = [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes($pair))
                    $request.Headers = @{ Authorization = "Basic $token" }
                }
                'bearer' {
                    $request.Headers = @{ Authorization = "Bearer $($Auth.Password)" }
                }
            }
        }

        Invoke-WebRequest @request | Out-Null
    }
}

function Send-PipelineNotification {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true, Position = 0)]
        [string]$Content,

        [Parameter(Mandatory = $true)]
        $Config
    )

    try {
        Send-WechatMessage -Content $Content -NotifyUrl $Config.NotifyUrl -SendTarget $Config.WechatTarget -Auth $Config.Auth
    }
    catch {
        Write-PipelineLog -Level WARN -Message "Notification failed: $($_.Exception.Message)"
    }
}

function Invoke-RedisCli {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$RedisHost,

        [Parameter(Mandatory = $true)]
        [string[]]$Arguments,

        [string]$InputValue,

        [ValidateRange(1, 65535)]
        [int]$RedisPort = 6379,

        [ValidateRange(0, 15)]
        [int]$RedisDatabase = 0,

        [string]$RedisCliPath = 'redis-cli'
    )

    if ($Arguments.Count -eq 0) {
        throw 'Redis command arguments are required.'
    }

    $command = Get-Command -Name $RedisCliPath -ErrorAction SilentlyContinue
    if (-not $command) {
        throw "redis-cli not found: $RedisCliPath"
    }
    $redisCli = if (-not [string]::IsNullOrWhiteSpace($command.Source)) { $command.Source } else { $command.Name }

    $redisArgs = @('-h', $RedisHost, '-p', [string]$RedisPort)
    if ($RedisDatabase -ne 0) {
        $redisArgs += @('-n', [string]$RedisDatabase)
    }
    $redisArgs += @('--raw')

    $oldOutputEncoding = $OutputEncoding
    $oldConsoleEncoding = $null
    try {
        $OutputEncoding = [Text.UTF8Encoding]::new($false)
        try {
            $oldConsoleEncoding = [Console]::OutputEncoding
            [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
        }
        catch {
            $oldConsoleEncoding = $null
        }

        if ($PSBoundParameters.ContainsKey('InputValue')) {
            $redisArgs += @('-x')
            $output = $InputValue | & $redisCli @redisArgs @Arguments
        }
        else {
            $output = & $redisCli @redisArgs @Arguments
        }
        $exitCode = $LASTEXITCODE
    }
    finally {
        $OutputEncoding = $oldOutputEncoding
        if ($null -ne $oldConsoleEncoding) {
            try {
                [Console]::OutputEncoding = $oldConsoleEncoding
            }
            catch {
            }
        }
    }

    if ($exitCode -ne 0) {
        throw "redis-cli failed with exit code $exitCode (host: $RedisHost, command: $($Arguments -join ' '))."
    }

    # redis-cli 在 --raw 模式下可能多输出一个空行；去掉尾部空元素，
    # 这样 GET 返回字符串，BLPOP 返回 key/value 两项。
    $output = @($output)
    while ($output.Count -gt 1 -and [string]::IsNullOrEmpty([string]$output[-1])) {
        $output = @($output[0..($output.Count - 2)])
    }
    if ($output.Count -eq 1) {
        return $output[0]
    }
    return $output
}

function Get-RedisSwitchState {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Key,

        [Parameter(Mandatory = $true)]
        [string]$RedisHost,

        [ValidateRange(1, 65535)]
        [int]$RedisPort = 6379,

        [ValidateRange(0, 15)]
        [int]$RedisDatabase = 0,

        [string]$RedisCliPath = 'redis-cli'
    )

    $rawOutput = Invoke-RedisCli `
        -RedisHost $RedisHost `
        -RedisPort $RedisPort `
        -RedisDatabase $RedisDatabase `
        -Arguments @('GET', $Key) `
        -RedisCliPath $RedisCliPath
    $raw = if ($null -eq $rawOutput) {
        ''
    }
    else {
        (@($rawOutput) | ForEach-Object { [string]$_ }) -join "`n"
    }
    $normalized = $raw.Trim().ToLowerInvariant()

    [pscustomobject]@{
        Key      = $Key
        RawValue = $raw
        IsSet    = -not [string]::IsNullOrWhiteSpace($raw)
        Enabled  = @('0', 'false', 'off') -notcontains $normalized
    }
}

function Get-PluginSwitchState {
    <#
    .SYNOPSIS
        读取插件总开关 biliup:plugin-enabled。

    .DESCRIPTION
        键缺失、空值、1 或其他非停用值表示启用；
        0、false、off（不区分大小写，忽略首尾空白）表示停用。

    .EXAMPLE
        Get-PluginSwitchState -RedisHost 127.0.0.1 | Format-List
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory = $true)]
        [string]$RedisHost,

        [ValidateRange(1, 65535)]
        [int]$RedisPort = 6379,

        [ValidateRange(0, 15)]
        [int]$RedisDatabase = 0,

        [string]$RedisCliPath = 'redis-cli'
    )

    Get-RedisSwitchState `
        -Key 'biliup:plugin-enabled' `
        -RedisHost $RedisHost `
        -RedisPort $RedisPort `
        -RedisDatabase $RedisDatabase `
        -RedisCliPath $RedisCliPath
}

function Test-PluginEnabled {
    <#
    .SYNOPSIS
        判断插件总开关是否启用。

    .DESCRIPTION
        读取 biliup:plugin-enabled 并返回布尔值。读取失败时抛出异常，
        调用方应按停用处理并记录错误。
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory = $true)]
        [string]$RedisHost,

        [ValidateRange(1, 65535)]
        [int]$RedisPort = 6379,

        [ValidateRange(0, 15)]
        [int]$RedisDatabase = 0,

        [string]$RedisCliPath = 'redis-cli'
    )

    $state = Get-PluginSwitchState `
        -RedisHost $RedisHost `
        -RedisPort $RedisPort `
        -RedisDatabase $RedisDatabase `
        -RedisCliPath $RedisCliPath
    return [bool]$state.Enabled
}

function Get-UploadSwitchState {
    <#
    .SYNOPSIS
        读取插件总开关和上传总开关，返回最终有效上传状态。

    .DESCRIPTION
        上传开关 biliup:upload-enabled 缺失、空值、1 或其他非停用值表示启用；
        0、false、off 表示停用。只有插件总开关和上传开关都启用时，
        返回对象的 Enabled 才为 true。

    .EXAMPLE
        Get-UploadSwitchState -RedisHost 127.0.0.1 | Format-List
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory = $true)]
        [string]$RedisHost,

        [ValidateRange(1, 65535)]
        [int]$RedisPort = 6379,

        [ValidateRange(0, 15)]
        [int]$RedisDatabase = 0,

        [string]$RedisCliPath = 'redis-cli'
    )

    $plugin = Get-PluginSwitchState `
        -RedisHost $RedisHost `
        -RedisPort $RedisPort `
        -RedisDatabase $RedisDatabase `
        -RedisCliPath $RedisCliPath
    $upload = Get-RedisSwitchState `
        -Key 'biliup:upload-enabled' `
        -RedisHost $RedisHost `
        -RedisPort $RedisPort `
        -RedisDatabase $RedisDatabase `
        -RedisCliPath $RedisCliPath

    [pscustomobject]@{
        PluginKey      = $plugin.Key
        PluginRawValue = $plugin.RawValue
        PluginIsSet    = $plugin.IsSet
        PluginEnabled  = $plugin.Enabled
        UploadKey      = $upload.Key
        UploadRawValue = $upload.RawValue
        UploadIsSet    = $upload.IsSet
        UploadEnabled  = $upload.Enabled
        Enabled        = ($plugin.Enabled -and $upload.Enabled)
    }
}

function Test-UploadEnabled {
    <#
    .SYNOPSIS
        判断最终有效上传状态是否启用。

    .DESCRIPTION
        同时读取 biliup:plugin-enabled 和 biliup:upload-enabled，
        只有两者都启用时返回 true。读取失败时抛出异常，调用方应停止
        消费任务并重试，不要按启用处理。
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory = $true)]
        [string]$RedisHost,

        [ValidateRange(1, 65535)]
        [int]$RedisPort = 6379,

        [ValidateRange(0, 15)]
        [int]$RedisDatabase = 0,

        [string]$RedisCliPath = 'redis-cli'
    )

    $state = Get-UploadSwitchState `
        -RedisHost $RedisHost `
        -RedisPort $RedisPort `
        -RedisDatabase $RedisDatabase `
        -RedisCliPath $RedisCliPath
    return [bool]$state.Enabled
}

function Test-UploadProfileName {
    <#
    .SYNOPSIS
        校验 profile 是否为合法的 B 站 UID 形式。

    .DESCRIPTION
        profile 只允许小写字母、数字、点、下划线和连字符，
        必须以字母或数字开头，最长 64 个字符。空值返回 false。
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [AllowNull()]
        [string]$Profile
    )

    if ([string]::IsNullOrWhiteSpace($Profile)) {
        return $false
    }
    return ($Profile.Trim() -cmatch '^[a-z0-9][a-z0-9._-]{0,63}$')
}

function Get-JsonDuplicateKeyNames {
    <#
    .SYNOPSIS
        扫描 JSON 文本中的重复对象键。

    .DESCRIPTION
        ConvertFrom-Json 会静默保留重复键的最后一个值；这里在解析前做一次
        轻量扫描，返回重复键名用于警告。只识别对象键，忽略字符串内容。
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [Parameter(Mandatory = $true)]
        [AllowEmptyString()]
        [string]$Json
    )

    $duplicates = [System.Collections.Generic.List[string]]::new()
    $containers = [System.Collections.Generic.Stack[object]]::new()
    $index = 0
    $length = $Json.Length
    while ($index -lt $length) {
        $character = $Json[$index]
        if ($character -eq [char]'{') {
            $containers.Push([pscustomobject]@{
                    Type = 'Object'
                    Keys = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
                })
            $index++
            continue
        }
        if ($character -eq [char]'[') {
            $containers.Push([pscustomobject]@{
                    Type = 'Array'
                    Keys = $null
                })
            $index++
            continue
        }
        if ($character -eq [char]'}' -or $character -eq [char]']') {
            if ($containers.Count -gt 0) {
                [void]$containers.Pop()
            }
            $index++
            continue
        }
        if ($character -ne [char]'"') {
            $index++
            continue
        }

        $stringStart = $index
        $index++
        while ($index -lt $length) {
            if ($Json[$index] -eq [char]'\') {
                $index += 2
                continue
            }
            if ($Json[$index] -eq [char]'"') {
                $index++
                break
            }
            $index++
        }

        $next = $index
        while ($next -lt $length -and [char]::IsWhiteSpace($Json[$next])) {
            $next++
        }
        if ($containers.Count -eq 0 -or
            $containers.Peek().Type -ne 'Object' -or
            $next -ge $length -or
            $Json[$next] -ne [char]':') {
            continue
        }

        $rawKey = $Json.Substring($stringStart, $index - $stringStart)
        try {
            $key = [string](ConvertFrom-Json -InputObject $rawKey -ErrorAction Stop)
        }
        catch {
            $key = $rawKey.Trim('"')
        }
        if (-not $containers.Peek().Keys.Add($key)) {
            [void]$duplicates.Add($key)
        }
    }
    return $duplicates.ToArray()
}

function Read-BiliupProfileConfig {
    <#
    .SYNOPSIS
        读取共享 profiles.json。

    .DESCRIPTION
        读取 OBS 录制目录下的 .biliup/profiles.json，校验 defaultProfile
        和 profiles 数组。文件缺失或损坏时返回 Loaded=false，不抛出异常。
        返回对象的 Warnings 包含可读的忽略原因，由调用方记录日志。
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    $result = [pscustomobject]@{
        Loaded         = $false
        Path           = $Path
        DefaultProfile = ''
        Profiles       = @{}
        ProfileList    = @()
        BvidProfiles   = [System.Collections.Hashtable]::new([System.StringComparer]::Ordinal)
        Warnings       = @()
        Error          = $null
    }

    if ([string]::IsNullOrWhiteSpace($Path)) {
        $result.Error = 'ProfileConfigPath is empty.'
        return $result
    }
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        $result.Error = "Profile config not found: $Path"
        return $result
    }

    $duplicateKeys = @()
    try {
        $raw = [IO.File]::ReadAllText($Path, [Text.UTF8Encoding]::new($false))
        $duplicateKeys = @(Get-JsonDuplicateKeyNames -Json $raw)
        $data = ConvertFrom-Json -InputObject $raw -ErrorAction Stop
    }
    catch {
        $result.Error = "Failed to read profile config '$Path': $($_.Exception.Message)"
        return $result
    }

    if ($null -eq $data -or $data -is [System.Array]) {
        $result.Error = "Profile config must be a JSON object: $Path"
        return $result
    }

    $warnings = @()
    foreach ($duplicateKey in $duplicateKeys) {
        $warnings += "Profile config contains duplicate key '$duplicateKey'; the last value is used."
    }
    $profiles = @{}
    $profileList = [System.Collections.Generic.List[object]]::new()
    $rawProfiles = @()

    $profilesProperty = $data.PSObject.Properties['profiles']
    if ($profilesProperty) {
        if ($data.profiles -is [System.Array]) {
            $rawProfiles = @($data.profiles)
        }
        elseif ($null -ne $data.profiles) {
            $warnings += 'Profile config profiles must be an array; ignored.'
        }
    }

    foreach ($item in $rawProfiles) {
        if ($null -eq $item) {
            $warnings += 'Profile config contains a null item; ignored.'
            continue
        }
        $uid = [string]$item.uid
        if (-not (Test-UploadProfileName -Profile $uid)) {
            $warnings += "Ignored invalid profile uid '$uid'."
            continue
        }
        $uid = $uid.Trim()
        if ($profiles.ContainsKey($uid)) {
            $warnings += "Ignored duplicate profile uid '$uid'."
            continue
        }
        $name = [string]$item.name
        if ([string]::IsNullOrWhiteSpace($name)) {
            $name = $uid
        }
        $entry = [pscustomobject]@{
            Uid  = $uid
            Name = $name.Trim()
        }
        $profiles[$uid] = $entry
        [void]$profileList.Add($entry)
    }

    $defaultProfile = [string]$data.defaultProfile
    if (-not [string]::IsNullOrWhiteSpace($defaultProfile)) {
        $defaultProfile = $defaultProfile.Trim()
    }
    if ($defaultProfile -and -not $profiles.ContainsKey($defaultProfile)) {
        $warnings += "Ignored defaultProfile '$defaultProfile' because it is not in profiles."
        $defaultProfile = ''
    }

    $bvidProfiles = [System.Collections.Hashtable]::new([System.StringComparer]::Ordinal)
    $rawBvidProfiles = $null
    $bvidProfilesProperty = $data.PSObject.Properties['bvidProfiles']
    if ($bvidProfilesProperty) {
        $rawBvidProfiles = $bvidProfilesProperty.Value
    }
    $bvidEntries = @()
    if ($null -ne $rawBvidProfiles) {
        if ($rawBvidProfiles -is [System.Collections.IDictionary]) {
            foreach ($bvidKey in $rawBvidProfiles.Keys) {
                $bvidEntries += [pscustomobject]@{
                    Bvid = [string]$bvidKey
                    Uid  = [string]$rawBvidProfiles[$bvidKey]
                }
            }
        }
        elseif ($rawBvidProfiles -is [System.Management.Automation.PSCustomObject]) {
            foreach ($property in $rawBvidProfiles.PSObject.Properties) {
                $bvidEntries += [pscustomobject]@{
                    Bvid = [string]$property.Name
                    Uid  = [string]$property.Value
                }
            }
        }
        else {
            $warnings += 'Profile config bvidProfiles must be an object; ignored.'
        }
    }

    foreach ($entry in $bvidEntries) {
        $bvidKey = [string]$entry.Bvid
        if ($bvidKey -cnotmatch '\ABV[0-9A-Za-z]+\z') {
            $warnings += "Ignored invalid bvidProfiles key '$bvidKey'."
            continue
        }
        $uid = [string]$entry.Uid
        if ([string]::IsNullOrWhiteSpace($uid)) {
            $warnings += "Ignored bvidProfiles binding '$bvidKey' because its profile is empty."
            continue
        }
        $uid = $uid.Trim()
        if (-not $profiles.ContainsKey($uid)) {
            $warnings += "Ignored bvidProfiles binding '$bvidKey' because profile '$uid' is not in profiles."
            continue
        }
        if ($bvidProfiles.ContainsKey($bvidKey)) {
            $warnings += "Ignored duplicate bvidProfiles key '$bvidKey'."
            continue
        }
        $bvidProfiles[$bvidKey] = $uid
    }

    $result.Loaded = $true
    $result.DefaultProfile = $defaultProfile
    $result.Profiles = $profiles
    $result.ProfileList = $profileList.ToArray()
    $result.BvidProfiles = $bvidProfiles
    $result.Warnings = $warnings
    return $result
}

function Resolve-BiliupProfile {
    <#
    .SYNOPSIS
        把任务 profile 解析为 biliup cookie 文件和参数。

    .DESCRIPTION
        解析顺序：bvidProfiles 显式绑定 -> 任务 profile -> 全局 defaultProfile。
        BVID 有绑定时，effective profile 必须是绑定 UID；任务 profile 为空时
        使用绑定 UID，不一致时抛出异常。BVID 存在但没有 effective profile 时
        也抛出异常，避免静默使用 biliup 默认 cookie。
        cookie 解析顺序：本地 Profiles.<UID>.CookieFile ->
        <CookieDirectory>/biliup-<UID>.json -> 失败。
        找不到 cookie、profile 非法或不在全局白名单时抛出异常，
        由调用方负责失败列表和通知。
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$Config,

        [Parameter(Mandatory = $true)]
        [string]$ConfigDirectory,

        [AllowNull()]
        [string]$Profile,

        [AllowNull()]
        [pscustomobject]$ProfileConfig,

        [AllowNull()]
        [string]$Bvid
    )

    $requested = ''
    if (-not [string]::IsNullOrWhiteSpace($Profile)) {
        $requested = $Profile.Trim()
    }

    $bvidValue = ''
    if (-not [string]::IsNullOrWhiteSpace($Bvid)) {
        $bvidValue = $Bvid.Trim()
        if ($bvidValue -cnotmatch '\ABV[0-9A-Za-z]+\z') {
            throw "Invalid BVID '$bvidValue'. Expected ^BV[0-9A-Za-z]+$ (case-sensitive)."
        }
    }

    $globalDefault = ''
    $whitelist = @{}
    $bvidProfiles = $null
    if ($ProfileConfig -and $ProfileConfig.Loaded) {
        $globalDefault = [string]$ProfileConfig.DefaultProfile
        $whitelist = $ProfileConfig.Profiles
        if ($ProfileConfig.PSObject.Properties['BvidProfiles']) {
            $bvidProfiles = $ProfileConfig.BvidProfiles
        }
    }

    $boundProfile = ''
    if ($bvidValue -and $bvidProfiles -is [System.Collections.IDictionary]) {
        foreach ($bindingKey in $bvidProfiles.Keys) {
            if ([string]$bindingKey -ceq $bvidValue) {
                $boundProfile = [string]$bvidProfiles[$bindingKey]
                break
            }
        }
    }
    $bvidBound = [bool]$boundProfile
    if ($bvidBound -and $requested -and $requested -cne $boundProfile) {
        throw "BVID '$bvidValue' is bound to profile '$boundProfile', but task profile is '$requested'."
    }

    $effective = if ($bvidBound) { $boundProfile } else { $requested }
    if (-not $bvidBound -and $requested) {
        if (-not (Test-UploadProfileName -Profile $requested)) {
            throw "Invalid upload profile '$requested'. Expected ^[a-z0-9][a-z0-9._-]{0,63}$."
        }
        if ($ProfileConfig -and $ProfileConfig.Loaded -and -not $whitelist.ContainsKey($requested)) {
            throw "Upload profile '$requested' is not in profile config '$($ProfileConfig.Path)'."
        }
    }
    elseif (-not $bvidBound -and -not $requested -and $ProfileConfig -and $ProfileConfig.Loaded -and $globalDefault) {
        $effective = $globalDefault
    }

    if ($bvidValue -and -not $effective) {
        throw "BVID '$bvidValue' has no explicit binding and no effective profile; refusing to use biliup default cookie."
    }

    if (-not $effective) {
        return [pscustomobject]@{
            Profile    = ''
            CookieFile = $null
            BiliupArgs = $null
            Legacy     = $true
            IsDefault  = $false
            BvidBound  = $false
        }
    }

    if (-not (Test-UploadProfileName -Profile $effective)) {
        throw "Invalid effective upload profile '$effective'."
    }
    if ($ProfileConfig -and $ProfileConfig.Loaded -and -not $whitelist.ContainsKey($effective)) {
        throw "Effective upload profile '$effective' is not in profile config '$($ProfileConfig.Path)'."
    }

    $cookieFile = $null
    $biliupArgs = $null
    if ($Config.ContainsKey('Profiles') -and $Config.Profiles) {
        $configuredProfiles = $Config.Profiles
        if ($configuredProfiles.ContainsKey($effective)) {
            $entry = $configuredProfiles[$effective]
            if ($entry -is [System.Collections.IDictionary]) {
                if ($entry.Contains('CookieFile')) {
                    $cookieFile = [string]$entry['CookieFile']
                }
                if ($entry.Contains('BiliupArgs') -and $entry['BiliupArgs']) {
                    $biliupArgs = @($entry['BiliupArgs'])
                }
            }
            else {
                throw "Profiles entry for '$effective' must be a hashtable."
            }
        }
    }

    if ([string]::IsNullOrWhiteSpace($cookieFile)) {
        $cookieDirectory = ''
        if ($Config.ContainsKey('CookieDirectory')) {
            $cookieDirectory = [string]$Config.CookieDirectory
        }
        if ([string]::IsNullOrWhiteSpace($cookieDirectory)) {
            throw "No CookieFile configured for profile '$effective' and CookieDirectory is empty."
        }
        $cookieFile = Join-Path $cookieDirectory "biliup-$effective.json"
    }

    if (-not [IO.Path]::IsPathRooted($cookieFile)) {
        $cookieFile = Join-Path $ConfigDirectory $cookieFile
    }
    if (-not (Test-Path -LiteralPath $cookieFile -PathType Leaf)) {
        throw "Cookie file for profile '$effective' not found: $cookieFile"
    }

    $resolvedCookie = (Resolve-Path -LiteralPath $cookieFile).Path
    return [pscustomobject]@{
        Profile    = $effective
        CookieFile = $resolvedCookie
        BiliupArgs = $biliupArgs
        Legacy     = $false
        IsDefault  = ([string]::IsNullOrWhiteSpace($requested) -and -not $bvidBound -and $effective -eq $globalDefault)
        BvidBound  = $bvidBound
    }
}

function Get-BiliupBvidOwner {
    <#
    .SYNOPSIS
        调用 B 站 view API 查询 BVID 的 owner UID。

    .DESCRIPTION
        请求 https://api.bilibili.com/x/web-interface/view?bvid=<BVID>，
        校验 code == 0 且 data.owner.mid 存在，返回 owner UID 字符串。
        传入 CookieFile 时从 cookie_info.cookies 构造 Cookie 请求头，
        不会输出 cookie 内容。Windows PowerShell 5.1 会显式启用 TLS 1.2。
        网络错误、接口返回非 0、缺少 owner 或响应无法解析都抛出异常，
        由调用方失败关闭。
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Bvid,

        [AllowNull()]
        [string]$CookieFile,

        [ValidateRange(1, 120)]
        [int]$TimeoutSec = 15
    )

    if ([string]::IsNullOrWhiteSpace($Bvid)) {
        throw 'Bvid cannot be empty.'
    }
    $bvidValue = $Bvid.Trim()
    if ($bvidValue -cnotmatch '^BV[0-9A-Za-z]+$') {
        throw "Invalid BVID '$bvidValue'. Expected ^BV[0-9A-Za-z]+$ (case-sensitive)."
    }

    if ($PSVersionTable.PSVersion.Major -lt 6) {
        try {
            $protocol = [Net.ServicePointManager]::SecurityProtocol
            if (($protocol -band [Net.SecurityProtocolType]::Tls12) -eq 0) {
                [Net.ServicePointManager]::SecurityProtocol = $protocol -bor [Net.SecurityProtocolType]::Tls12
            }
        }
        catch {
            throw "Failed to enable TLS 1.2 for Bilibili view API: $($_.Exception.Message)"
        }
    }

    $headers = @{
        'User-Agent' = 'perfect_bili_record_upload/1.1.6'
    }
    if (-not [string]::IsNullOrWhiteSpace($CookieFile)) {
        $cookiePath = $CookieFile.Trim()
        if (-not [IO.Path]::IsPathRooted($cookiePath)) {
            $cookiePath = Join-Path (Get-Location).Path $cookiePath
        }
        if (-not (Test-Path -LiteralPath $cookiePath -PathType Leaf)) {
            throw "Cookie file for BVID owner check not found: $cookiePath"
        }

        try {
            $cookieRaw = [IO.File]::ReadAllText($cookiePath, [Text.UTF8Encoding]::new($false))
            $cookieData = ConvertFrom-Json -InputObject $cookieRaw -ErrorAction Stop
            $cookieItems = @()
            if ($cookieData.PSObject.Properties['cookie_info'] -and $cookieData.cookie_info) {
                if ($cookieData.cookie_info.PSObject.Properties['cookies']) {
                    $cookieItems = @($cookieData.cookie_info.cookies)
                }
            }
            $cookiePairs = [System.Collections.Generic.List[string]]::new()
            foreach ($cookie in $cookieItems) {
                if ($null -eq $cookie) {
                    continue
                }
                $cookieName = [string]$cookie.name
                if ([string]::IsNullOrWhiteSpace($cookieName)) {
                    continue
                }
                $cookiePairs.Add("$cookieName=$([string]$cookie.value)")
            }
            if ($cookiePairs.Count -eq 0) {
                throw 'cookie_info.cookies is empty.'
            }
            $headers['Cookie'] = $cookiePairs -join '; '
        }
        catch {
            throw "Failed to build cookie header from '$cookiePath': $($_.Exception.Message)"
        }
    }

    $uri = "https://api.bilibili.com/x/web-interface/view?bvid=$bvidValue"
    try {
        $response = Invoke-RestMethod -Uri $uri -Method Get -Headers $headers -TimeoutSec $TimeoutSec -ErrorAction Stop
    }
    catch {
        throw "Bilibili view API request failed for BVID '$bvidValue': $($_.Exception.Message)"
    }

    if ($response -is [string]) {
        try {
            $response = ConvertFrom-Json -InputObject $response -ErrorAction Stop
        }
        catch {
            throw "Bilibili view API returned invalid JSON for BVID '$bvidValue': $($_.Exception.Message)"
        }
    }
    if ($null -eq $response -or -not $response.PSObject.Properties['code']) {
        throw "Bilibili view API response is missing code for BVID '$bvidValue'."
    }

    $codeText = [string]$response.code
    if ([string]::IsNullOrWhiteSpace($codeText)) {
        throw "Bilibili view API response is missing code for BVID '$bvidValue'."
    }
    if ($codeText -ne '0') {
        $apiMessage = ''
        if ($response.PSObject.Properties['message'] -and -not [string]::IsNullOrWhiteSpace([string]$response.message)) {
            $apiMessage = ": $([string]$response.message)"
        }
        throw "Bilibili view API returned code $codeText for BVID '$bvidValue'$apiMessage"
    }

    $ownerMid = $null
    if ($response.PSObject.Properties['data'] -and $null -ne $response.data) {
        $dataObject = $response.data
        if ($dataObject.PSObject.Properties['owner'] -and $null -ne $dataObject.owner) {
            $ownerObject = $dataObject.owner
            if ($ownerObject.PSObject.Properties['mid']) {
                $ownerMid = $ownerObject.mid
            }
        }
    }
    if ($null -eq $ownerMid -or [string]::IsNullOrWhiteSpace([string]$ownerMid)) {
        throw "Bilibili view API response has no data.owner.mid for BVID '$bvidValue'."
    }
    return ([string]$ownerMid).Trim()
}

function Resolve-UploadQueueFilePath {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [AllowNull()]
        [object]$InputObject
    )

    if ($null -eq $InputObject) {
        throw 'Cannot resolve an upload file from a null input object.'
    }

    if ($InputObject -is [string]) {
        if ([string]::IsNullOrWhiteSpace($InputObject)) {
            throw 'Cannot resolve an upload file from an empty path.'
        }
        return $InputObject
    }

    if ($InputObject -is [IO.FileInfo]) {
        return $InputObject.FullName
    }

    if ($InputObject -is [IO.DirectoryInfo]) {
        throw "Directory input is not supported: $($InputObject.FullName)"
    }

    if ($InputObject -is [System.Collections.IDictionary]) {
        foreach ($key in @('OutputFiles', 'OutputPath', 'Path', 'FullName')) {
            if ($InputObject.Contains($key)) {
                Resolve-UploadQueueFilePath -InputObject $InputObject[$key]
                return
            }
        }
        throw 'Cannot resolve an upload file from the dictionary input. Expected OutputFiles, OutputPath, Path, or FullName.'
    }

    if ($InputObject -is [System.Collections.IEnumerable]) {
        foreach ($item in $InputObject) {
            Resolve-UploadQueueFilePath -InputObject $item
        }
        return
    }

    $properties = $InputObject.PSObject.Properties
    foreach ($propertyName in @('OutputFiles', 'OutputPath', 'Path', 'FullName')) {
        if ($properties[$propertyName]) {
            Resolve-UploadQueueFilePath -InputObject $properties[$propertyName].Value
            return
        }
    }

    throw "Cannot resolve an upload file from input object of type '$($InputObject.GetType().FullName)'. Expected Split-Video/Invoke-VideoRender output, FileInfo, or a path string."
}

function Add-UploadQueue {
    <#
    .SYNOPSIS
        把渲染/拆分产物加入 Redis 上传队列。

    .DESCRIPTION
        每个文件生成一条 JSON，按输入顺序 RPUSH 到上传队列。
        支持管道输入：
            Split-Video ... | Add-UploadQueue -Bvid BV... -RedisHost 127.0.0.1
            Invoke-VideoRender ... | Add-UploadQueue -Bvid BV... -RedisHost 127.0.0.1
            Get-ChildItem ... | Add-UploadQueue -Bvid BV... -RedisHost 127.0.0.1

        默认不输出结果；加 -PassThru 返回每条队列项。
        加 -WhatIf 只显示将要写入的队列项，不连接 Redis。

    .PARAMETER InputObject
        Split-Video / Invoke-VideoRender 的返回对象、FileInfo、路径字符串，或这些对象的数组。

    .PARAMETER Bvid
        上传目标视频的 bvid。上传 worker 会执行 biliup append --vid <bvid> <filename>。

    .PARAMETER QueueKey
        Redis 列表键，默认 biliup:render-list。source/拆分文件走 direct flow；
        旧的 biliup:upload-list 只用于输出目录里的渲染 MP4。

    .PARAMETER RedisHost
        Redis 主机，默认取 $env:REDIS_HOST，否则 127.0.0.1。

    .PARAMETER RedisPort
        Redis 端口，默认 6379。

    .PARAMETER RedisDatabase
        Redis 数据库编号，默认 0。

    .PARAMETER RedisCliPath
        redis-cli 路径，默认 redis-cli。密码可通过 REDISCLI_AUTH 环境变量传入。

    .PARAMETER FileNameStyle
        filename 字段使用文件名（Leaf）还是绝对路径（FullName）。默认 Leaf。
        当前 NAS 上的 Node-RED 上传流程只接受文件名，不能带 X:\ 这样的路径。
        队列项默认只包含 filename 和 bvid；需要附加其他字段时用 -Metadata。

    .PARAMETER Profile
        可选的 B 站 UID，写入队列项的 profile 字段。空字符串视为未提供。
        只允许 ^[a-z0-9][a-z0-9._-]{0,63}$，用于上传端选择 biliup cookie。

    .PARAMETER Metadata
        额外合并到队列项的字段，例如 @{ title = '...'; tag = '...' }。
        不能覆盖 filename / bvid / profile。

    .PARAMETER PassThru
        输出每条队列项的结果对象。

    .EXAMPLE
        Split-Video .\a.mkv 10:00 20:00 |
            Add-UploadQueue -Bvid BV1xxxxxxxxx -Profile 123456789 -RedisHost 127.0.0.1

    .EXAMPLE
        Invoke-VideoRender -InputPath .\a.mkv -OutputPath .\out\a.mp4 |
            Add-UploadQueue -Bvid BV1xxxxxxxxx -RedisHost 127.0.0.1 -WhatIf -PassThru

    .EXAMPLE
        $result = Split-Video .\a.mkv 10:00 20:00
        $result.OutputFiles | Where-Object SizeBytes -gt 1GB |
            Add-UploadQueue -Bvid BV1xxxxxxxxx -RedisHost 127.0.0.1 -PassThru
    #>
    [CmdletBinding(SupportsShouldProcess = $true)]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory = $true, ValueFromPipeline = $true, Position = 0)]
        [Alias('Path', 'FullName')]
        [AllowNull()]
        [object]$InputObject,

        [Parameter(Mandatory = $true, ValueFromPipelineByPropertyName = $true)]
        [ValidateNotNullOrEmpty()]
        [string]$Bvid,

        [string]$QueueKey = 'biliup:render-list',
        [string]$RedisHost = $(if ($env:REDIS_HOST) { $env:REDIS_HOST } else { '127.0.0.1' }),
        [ValidateRange(1, 65535)]
        [int]$RedisPort = 6379,
        [ValidateRange(0, 15)]
        [int]$RedisDatabase = 0,
        [string]$RedisCliPath = 'redis-cli',
        [ValidateSet('Leaf', 'FullName')]
        [string]$FileNameStyle = 'Leaf',
        [string]$Profile,
        [hashtable]$Metadata,
        [switch]$PassThru
    )

    begin {
        if ([string]::IsNullOrWhiteSpace($Bvid)) {
            throw 'Bvid cannot be empty.'
        }
        if ($Bvid -notmatch '^BV[0-9A-Za-z]+$') {
            throw "Invalid Bvid '$Bvid'. Expected BV followed by letters or digits."
        }
        if ([string]::IsNullOrWhiteSpace($QueueKey)) {
            throw 'QueueKey cannot be empty.'
        }
        if ([string]::IsNullOrWhiteSpace($RedisHost)) {
            throw 'RedisHost cannot be empty.'
        }

        $normalizedProfile = $null
        if (-not [string]::IsNullOrWhiteSpace($Profile)) {
            $normalizedProfile = $Profile.Trim()
            if (-not (Test-UploadProfileName -Profile $normalizedProfile)) {
                throw "Invalid Profile '$Profile'. Expected ^[a-z0-9][a-z0-9._-]{0,63}$."
            }
        }

        if ($Metadata) {
            foreach ($key in $Metadata.Keys) {
                if (@('filename', 'bvid', 'profile') -contains [string]$key) {
                    throw "Metadata cannot override reserved field '$key'."
                }
            }
        }

        $queued = [System.Collections.Generic.List[object]]::new()
    }

    process {
        $paths = @(Resolve-UploadQueueFilePath -InputObject $InputObject)
        if ($paths.Count -eq 0) {
            throw 'No upload files were found in the input object.'
        }

        foreach ($path in $paths) {
            $item = Get-Item -LiteralPath $path -ErrorAction Stop
            if ($item.PSIsContainer) {
                throw "Upload input is a directory: $($item.FullName)"
            }
            $fullPath = $item.FullName

            $entry = [ordered]@{
                filename = if ($FileNameStyle -eq 'FullName') { $fullPath } else { $item.Name }
                bvid     = $Bvid
            }
            if ($null -ne $normalizedProfile) {
                $entry['profile'] = $normalizedProfile
            }
            if ($Metadata) {
                foreach ($key in $Metadata.Keys) {
                    $entry[[string]$key] = $Metadata[$key]
                }
            }
            $json = ConvertTo-Json -InputObject $entry -Compress -Depth 10

            $target = "$RedisHost`:$RedisPort/$QueueKey"
            if ($PSCmdlet.ShouldProcess($target, "RPUSH upload item for '$($item.Name)'")) {
                try {
                    $rawLength = Invoke-RedisCli `
                        -RedisHost $RedisHost `
                        -RedisPort $RedisPort `
                        -RedisDatabase $RedisDatabase `
                        -Arguments @('RPUSH', $QueueKey) `
                        -InputValue $json `
                        -RedisCliPath $RedisCliPath
                    $queueLength = 0
                    $lastValue = @($rawLength)[-1]
                    if (-not [int]::TryParse([string]$lastValue, [ref]$queueLength)) {
                        throw "Unexpected redis-cli RPUSH response: $rawLength"
                    }
                }
                catch {
                    $alreadyQueued = if ($queued.Count -gt 0) {
                        "Already queued: " + (($queued | ForEach-Object { $_.Path }) -join ', ') + '.'
                    }
                    else {
                        'No files were queued before this failure.'
                    }
                    throw "Failed to enqueue '$fullPath' to '$QueueKey' on '$RedisHost`:$RedisPort'. $alreadyQueued Payload: $json`n$($_.Exception.Message)"
                }

                $result = [pscustomobject]@{
                    Path        = $fullPath
                    FileName    = $item.Name
                    Profile     = $normalizedProfile
                    QueueKey    = $QueueKey
                    QueueLength = $queueLength
                    Json        = $json
                    Queued      = $true
                    Success     = $true
                }
                [void]$queued.Add($result)
                Write-Verbose "Queued '$fullPath' to '$QueueKey' (list length $queueLength)."
                if ($PassThru) {
                    $result
                }
            }
            elseif ($PassThru) {
                [pscustomobject]@{
                    Path        = $fullPath
                    FileName    = $item.Name
                    Profile     = $normalizedProfile
                    QueueKey    = $QueueKey
                    QueueLength = $null
                    Json        = $json
                    Queued      = $false
                    Success     = $true
                }
            }
        }
    }
}

Export-ModuleMember -Function Write-PipelineLog, Send-WechatMessage, Send-PipelineNotification, Invoke-RedisCli, Get-PluginSwitchState, Test-PluginEnabled, Get-UploadSwitchState, Test-UploadEnabled, Test-UploadProfileName, Read-BiliupProfileConfig, Resolve-BiliupProfile, Get-BiliupBvidOwner, Add-UploadQueue
