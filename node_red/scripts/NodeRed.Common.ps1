#Requires -Version 5.1

$ErrorActionPreference = 'Stop'

$script:NodeRedRepoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$script:NodeRedCli = Join-Path $PSScriptRoot 'node-red-cli.mjs'

function Get-NodeRedRepoRoot {
    return $script:NodeRedRepoRoot
}

function Get-NodeRedDeployment {
    param([string]$RepoRoot = $script:NodeRedRepoRoot)
    $file = Join-Path $RepoRoot 'deployment.local.json'
    if (-not (Test-Path $file)) { return $null }
    return Get-Content $file -Raw | ConvertFrom-Json
}

function Resolve-NodeRedSetting {
    param(
        [psobject]$Deployment,
        [Parameter(Mandatory = $true)][string]$Name,
        [string]$Value
    )

    if (-not [string]::IsNullOrWhiteSpace($Value)) { return $Value }
    if ($Deployment -and $Deployment.$Name) { return [string]$Deployment.$Name }
    throw "Missing $Name; create node_red/deployment.local.json from deployment.example.json or pass the parameter"
}

function Resolve-NodeRedNode {
    $node = Get-Command node -ErrorAction Stop
    return $node.Source
}

function Read-NodeRedOpField {
    param(
        [Parameter(Mandatory = $true)][string]$Item,
        [Parameter(Mandatory = $true)][string]$Field
    )

    $op = Get-Command op -ErrorAction Stop
    $value = & $op.Source read "$Item/$Field"
    $text = (($value -join "`n").TrimEnd("`r", "`n"))
    if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($text)) {
        throw "1Password read failed or returned empty for $Item/$Field; unlock/approve 1Password and retry"
    }
    return $text
}

function Get-NodeRedCredential {
    param(
        [string]$OnePasswordItem,
        [string]$Username
    )

    if ($OnePasswordItem) {
        return [pscustomobject]@{
            Username = Read-NodeRedOpField -Item $OnePasswordItem -Field 'username'
            Password = Read-NodeRedOpField -Item $OnePasswordItem -Field 'password'
        }
    }

    if ($env:NODE_RED_USERNAME -and $env:NODE_RED_PASSWORD) {
        return [pscustomobject]@{
            Username = $env:NODE_RED_USERNAME
            Password = $env:NODE_RED_PASSWORD
        }
    }

    if ([string]::IsNullOrWhiteSpace($Username)) {
        $Username = Read-Host 'Node-RED Admin username'
    }
    $secure = Read-Host 'Node-RED Admin password' -AsSecureString
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    try {
        $password = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
    }
    finally {
        [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
    }
    if ([string]::IsNullOrWhiteSpace($Username) -or [string]::IsNullOrWhiteSpace($password)) {
        throw 'Node-RED username/password must not be empty'
    }
    return [pscustomobject]@{
        Username = $Username
        Password = $password
    }
}

function Invoke-NodeRedCli {
    param(
        [Parameter(Mandatory = $true)][string[]]$Arguments,
        [psobject]$Credential
    )

    if ($Credential -and ([string]::IsNullOrWhiteSpace($Credential.Username) -or [string]::IsNullOrWhiteSpace($Credential.Password))) {
        throw 'Node-RED credential is empty; check 1Password item fields or environment variables'
    }
    $node = Resolve-NodeRedNode
    $oldUser = $env:NODE_RED_USERNAME
    $oldPass = $env:NODE_RED_PASSWORD
    try {
        if ($Credential) {
            $env:NODE_RED_USERNAME = $Credential.Username
            $env:NODE_RED_PASSWORD = $Credential.Password
        }
        & $node $script:NodeRedCli @Arguments
        if ($LASTEXITCODE -ne 0) {
            throw "node-red-cli failed with exit code $LASTEXITCODE"
        }
    }
    finally {
        if ($null -eq $oldUser) { Remove-Item Env:NODE_RED_USERNAME -ErrorAction SilentlyContinue }
        else { $env:NODE_RED_USERNAME = $oldUser }
        if ($null -eq $oldPass) { Remove-Item Env:NODE_RED_PASSWORD -ErrorAction SilentlyContinue }
        else { $env:NODE_RED_PASSWORD = $oldPass }
    }
}

function Assert-NodeRedParam {
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [string]$Value
    )
    if ([string]::IsNullOrWhiteSpace($Value)) {
        throw "Missing $Name; create node_red/deployment.local.json from deployment.example.json or pass the parameter"
    }
}

function Invoke-NodeRedSsh {
    param(
        [Parameter(Mandatory = $true)][string]$Command,
        [string]$SshHost = $null
    )

    Assert-NodeRedParam -Name 'SshHost' -Value $SshHost
    $output = & ssh -o BatchMode=yes -o IdentityAgent=none $SshHost $Command
    if ($LASTEXITCODE -ne 0) {
        throw "ssh command failed: $Command"
    }
    return ($output -join "`n")
}

function Copy-NodeRedToNas {
    param(
        [Parameter(Mandatory = $true)][string]$Local,
        [Parameter(Mandatory = $true)][string]$Remote,
        [string]$SshHost = $null
    )

    Assert-NodeRedParam -Name 'SshHost' -Value $SshHost
    & scp -q -r -o BatchMode=yes -o IdentityAgent=none $Local "${SshHost}:${Remote}"
    if ($LASTEXITCODE -ne 0) {
        throw "scp failed: $Local -> ${SshHost}:${Remote}"
    }
}

function Assert-NodeRedIdle {
    param(
        [string]$SshHost = $null,
        [string]$Container = $null,
        [string]$RedisContainer = $null
    )

    Assert-NodeRedParam -Name 'SshHost' -Value $SshHost
    Assert-NodeRedParam -Name 'Container' -Value $Container
    Assert-NodeRedParam -Name 'RedisContainer' -Value $RedisContainer
    $processing = (Invoke-NodeRedSsh -SshHost $SshHost -Command "docker exec $RedisContainer redis-cli GET biliup:processing:uploading").Trim()
    if ($processing) {
        throw 'biliup:processing:uploading is not empty; wait for the current upload to finish'
    }
    $processes = (Invoke-NodeRedSsh -SshHost $SshHost -Command "docker exec $Container pgrep -af 'biliup.*append' || true").Trim()
    if ($processes) {
        throw "biliup append process is running: $processes"
    }
}

function Get-NodeRedSettingsHash {
    param(
        [string]$SshHost = $null,
        [string]$Container = $null
    )

    Assert-NodeRedParam -Name 'SshHost' -Value $SshHost
    Assert-NodeRedParam -Name 'Container' -Value $Container
    $result = (Invoke-NodeRedSsh -SshHost $SshHost -Command "docker exec $Container sha256sum /data/settings.js").Trim()
    return ($result -split '\s+')[0]
}

function Compare-NodeRedPackage {
    param(
        [string]$RepoRoot = $script:NodeRedRepoRoot,
        [string]$SshHost = $null,
        [string]$Container = $null
    )

    Assert-NodeRedParam -Name 'SshHost' -Value $SshHost
    Assert-NodeRedParam -Name 'Container' -Value $Container
    $localFile = Join-Path $RepoRoot 'package.json'
    if (-not (Test-Path $localFile)) { return @() }
    $local = Get-Content $localFile -Raw | ConvertFrom-Json
    $remoteRaw = Invoke-NodeRedSsh -SshHost $SshHost -Command "docker exec $Container cat /data/package.json"
    $remote = $remoteRaw | ConvertFrom-Json
    $localDeps = @{}
    $remoteDeps = @{}
    if ($local.dependencies) {
        foreach ($property in $local.dependencies.PSObject.Properties) { $localDeps[$property.Name] = [string]$property.Value }
    }
    if ($remote.dependencies) {
        foreach ($property in $remote.dependencies.PSObject.Properties) { $remoteDeps[$property.Name] = [string]$property.Value }
    }
    $names = @(@($localDeps.Keys) + @($remoteDeps.Keys) | Sort-Object -Unique)
    $diffs = @()
    foreach ($name in $names) {
        if ($localDeps[$name] -ne $remoteDeps[$name]) {
            $diffs += "$name local=$($localDeps[$name]) remote=$($remoteDeps[$name])"
        }
    }
    return $diffs
}

function Install-NodeRedDeps {
    param(
        [string]$SshHost = $null,
        [string]$Container = $null
    )

    Assert-NodeRedParam -Name 'SshHost' -Value $SshHost
    Assert-NodeRedParam -Name 'Container' -Value $Container
    Invoke-NodeRedSsh -SshHost $SshHost -Command "docker exec $Container sh -c 'cd /data && npm install --no-audit --no-fund'" | Out-Null
    Invoke-NodeRedSsh -SshHost $SshHost -Command "docker restart $Container" | Out-Null
    Start-Sleep -Seconds 3
    Invoke-NodeRedSsh -SshHost $SshHost -Command "docker logs --tail 20 $Container" | Out-Null
}

function Deploy-NodeRedUibuilder {
    param(
        [string]$RepoRoot = $script:NodeRedRepoRoot,
        [string]$DataDir = $null,
        [string]$SshHost = $null
    )

    Assert-NodeRedParam -Name 'DataDir' -Value $DataDir
    Assert-NodeRedParam -Name 'SshHost' -Value $SshHost
    $localSrc = Join-Path $RepoRoot 'uibuilder\biliup\src'
    if (-not (Test-Path $localSrc)) { return }
    $timestamp = (Get-Date).ToString('yyyyMMdd-HHmmss')
    $remoteTemp = "/tmp/nodered-uibuilder-$timestamp"
    $remoteSrc = "$DataDir/uibuilder/biliup/src"
    Invoke-NodeRedSsh -SshHost $SshHost -Command "rm -rf $remoteTemp; mkdir -p $remoteTemp" | Out-Null
    Copy-NodeRedToNas -SshHost $SshHost -Local $localSrc -Remote "${remoteTemp}/"
    Invoke-NodeRedSsh -SshHost $SshHost -Command "set -e; mkdir -p $DataDir/backups/$timestamp; if [ -d $remoteSrc ]; then cp -a $remoteSrc $DataDir/backups/$timestamp/uibuilder-src; fi; rm -rf $remoteSrc; mkdir -p $remoteSrc; cp -a $remoteTemp/src/. $remoteSrc/; rm -rf $remoteTemp" | Out-Null
    Write-Host "Deployed uibuilder source (backup: $DataDir/backups/$timestamp/uibuilder-src)"
}
