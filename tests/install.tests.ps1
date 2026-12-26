$ErrorActionPreference = "Stop"
$installer = Join-Path (Split-Path $PSScriptRoot -Parent) "install.ps1"
$originalArchitecture = $env:PROCESSOR_ARCHITECTURE
$originalExitCode = $global:LASTEXITCODE

function New-TestRelease {
    param([string]$Tag, [bool]$Preview, [string[]]$Architectures = @("x86_64", "arm64"))

    $distro = ($Tag -split '\.')[0]
    $prefix = if ($Preview) { "$distro-Preview" } else { $distro }
    $assets = foreach ($arch in $Architectures) {
        $name = "$prefix-$arch.wsl"
        [pscustomobject]@{
            name = $name
            state = "uploaded"
            browser_download_url = "https://example.test/$Tag/$name"
        }
    }
    [pscustomobject]@{
        tag_name = $Tag
        draft = $false
        prerelease = $Preview
        assets = @($assets)
    }
}

function Reset-Mocks {
    $global:Pages = @{}
    $global:Calls = @()
    $global:Warnings = @()
    $global:WarningsAtInstall = @()
    $global:DownloadedUrl = $null
    $global:DownloadPath = $null
    $global:InstallArgs = $null
    $global:LaunchArgs = $null
    $global:DistroExists = $false
    $global:InstallExitCode = 0
    $global:LaunchExitCode = 0
    $global:FailDownload = $false
    $global:FailApi = $false
}

function Invoke-RestMethod {
    param($Uri, $Headers, $ErrorAction)
    $global:Calls += $Uri
    if ($global:FailApi) { throw "simulated API failure" }
    if ($Uri -notmatch 'page=(\d+)$') { throw "Unexpected API URI: $Uri" }
    $page = [int]$Matches[1]
    if ($global:Pages.ContainsKey($page)) { return $global:Pages[$page] }
}

function Invoke-WebRequest {
    param($Uri, $OutFile, [switch]$UseBasicParsing, $ErrorAction)
    $global:DownloadedUrl = $Uri
    $global:DownloadPath = $OutFile
    [System.IO.File]::WriteAllText($OutFile, "fixture")
    if ($global:FailDownload) { throw "simulated download failure" }
}

function Write-Warning {
    param([string]$Message)
    $global:Warnings += $Message
}

function wsl {
    if ($args[0] -eq "-d" -and $args.Count -eq 4 -and $args[2] -eq "-e" -and $args[3] -eq "true") {
        $global:LASTEXITCODE = if ($global:DistroExists) { 0 } else { 1 }
    }
    elseif ($args[0] -eq "-d" -and $args.Count -eq 2) {
        $global:LaunchArgs = @($args)
        $global:LASTEXITCODE = $global:LaunchExitCode
    }
    elseif ($args[0] -eq "--install") {
        $global:WarningsAtInstall = @($global:Warnings)
        $global:InstallArgs = @($args)
        if (-not (Test-Path -LiteralPath $args[2])) { throw "Download is missing during installation" }
        $global:LASTEXITCODE = $global:InstallExitCode
    }
    else {
        throw "Unexpected WSL arguments: $args"
    }
}

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw $Message }
}

function Assert-Failure {
    param([scriptblock]$Action, [string]$Message)
    $caught = $null
    try { & $Action } catch { $caught = $_ }
    if ($null -eq $caught -or $caught.Exception.Message -notlike "*$Message*") {
        throw "Expected error containing '$Message', got: $caught"
    }
}

try {
    $env:PROCESSOR_ARCHITECTURE = "AMD64"
    Reset-Mocks
    $global:Pages[1] = @(
        (New-TestRelease "AL2027.0.20261218.3-Preview" $true),
        (New-TestRelease "AL2023.11.20260413.0" $false),
        (New-TestRelease "AL2023.12.20261219.0" $false)
    )
    & $installer
    Assert-True ($global:DownloadedUrl -like "*/AL2023.12.20261219.0/AL2023-x86_64.wsl") "Default must select the newest AL2023 release"
    Assert-True ($global:InstallArgs[4] -eq "AL2023" -and $global:InstallArgs[6] -eq 2) "Default name or WSL version is incorrect"
    Assert-True ($global:InstallArgs[7] -eq "--no-launch") "Installation must not launch an interactive session"
    Assert-True ($global:LaunchArgs.Count -eq 2 -and $global:LaunchArgs[1] -eq "AL2023") "Installed distribution must be launched separately"
    Assert-True (-not (Test-Path -LiteralPath $global:DownloadPath)) "Download was not cleaned up"

    Reset-Mocks
    $global:Pages[1] = @((New-TestRelease "AL2023.12.20261219.0" $false))
    & $installer -WslVersion 1
    Assert-True ($global:InstallArgs[6] -eq 1) "WSL 1 must remain available on x64"
    Assert-True ($global:Warnings.Count -eq 0) "x64 must not receive the ARM64 WSL 1 warning"

    $env:PROCESSOR_ARCHITECTURE = "ARM64"
    foreach ($distro in @("AL2023", "AL2027")) {
        Reset-Mocks
        $global:Pages[1] = @((New-TestRelease "$distro.0.20261224.0" $false))
        & $installer -Distro $distro -WslVersion 1
        Assert-True ($global:InstallArgs[6] -eq 1) "ARM64 WSL 1 must still be passed to WSL"
        Assert-True ($global:WarningsAtInstall.Count -eq 1 -and $global:WarningsAtInstall[0] -like "*$distro*use WSL 2 instead (-WslVersion 2)*") "ARM64 WSL 1 must warn before installation with WSL 2 guidance"
    }

    Reset-Mocks
    $global:Pages[1] = @(
        (New-TestRelease "AL2027.0.20261217.1-Preview" $true),
        (New-TestRelease "AL2027.0.20261218.3-Preview" $true)
    )
    $env:PROCESSOR_ARCHITECTURE = "ARM64"
    & $installer -Distro AL2027 -DistroName CustomLinux -WslVersion 2
    Assert-True ($global:DownloadedUrl -like "*/AL2027.0.20261218.3-Preview/AL2027-Preview-arm64.wsl") "Preview selection or architecture is incorrect"
    Assert-True ($global:InstallArgs[4] -eq "CustomLinux" -and $global:InstallArgs[6] -eq 2) "Custom name or WSL version was not passed through"
    Assert-True ($global:LaunchArgs[1] -eq "CustomLinux") "First-run launch must use the custom distribution name"

    Reset-Mocks
    $global:Pages[1] = @(
        (New-TestRelease "AL2027.0.20261225.0-Preview" $true),
        (New-TestRelease "AL2027.0.20261224.0" $false)
    )
    & $installer -Distro AL2027
    Assert-True ($global:DownloadedUrl -like "*/AL2027.0.20261224.0/AL2027-arm64.wsl") "Stable release must take precedence over a preview"
    Assert-True ($global:InstallArgs[4] -eq "AL2027") "AL2027 must be the default WSL name"
    Assert-True ($global:Warnings.Count -eq 0) "ARM64 WSL 2 must not receive a compatibility warning"

    Reset-Mocks
    $global:Pages[1] = @(1..100 | ForEach-Object { New-TestRelease "AL2023.1.20260413.$_" $false })
    $global:Pages[2] = @((New-TestRelease "AL2027.0.20261218.3-Preview" $true))
    & $installer -Distro AL2027
    Assert-True ($global:Calls.Count -eq 2 -and $global:DownloadedUrl -like "*/AL2027-Preview-arm64.wsl") "Release pagination failed"

    Reset-Mocks
    $global:Pages[1] = @(
        (New-TestRelease "AL2027.0.20261219.0" $false @("x86_64")),
        (New-TestRelease "AL2027.0.20261218.0" $false)
    )
    Assert-Failure { & $installer -Distro AL2027 } "expected AL2027-arm64.wsl"
    Assert-True ($null -eq $global:DownloadedUrl) "Missing asset must not fall back to an older release"

    Reset-Mocks
    Assert-Failure { & $installer -Distro AL2027 } "No published AL2027 release"

    Reset-Mocks
    $global:FailApi = $true
    Assert-Failure { & $installer -Distro AL2027 } "Cannot retrieve GitHub releases for AL2027"

    Reset-Mocks
    $global:DistroExists = $true
    Assert-Failure { & $installer } "already used"
    Assert-True ($global:Calls.Count -eq 0) "Existing distro should fail before querying GitHub"

    Reset-Mocks
    $global:Pages[1] = @((New-TestRelease "AL2027.0.20261224.0" $false))
    $global:FailDownload = $true
    Assert-Failure { & $installer -Distro AL2027 } "Cannot download"
    Assert-True (-not (Test-Path -LiteralPath $global:DownloadPath)) "Failed download was not cleaned up"

    Reset-Mocks
    $global:Pages[1] = @((New-TestRelease "AL2027.0.20261224.0" $false))
    $global:InstallExitCode = 42
    Assert-Failure { & $installer -Distro AL2027 } "WSL installation failed with exit code 42"
    Assert-True ($null -eq $global:LaunchArgs) "First-run session must not start after installation failure"
    Assert-True (-not (Test-Path -LiteralPath $global:DownloadPath)) "Download was not cleaned up after WSL failure"

    Reset-Mocks
    $global:Pages[1] = @((New-TestRelease "AL2027.0.20261224.0" $false))
    $global:LaunchExitCode = 127
    Assert-Failure { & $installer -Distro AL2027 } "WSL installed AL2027, but the first-run session exited with code 127"
    Assert-True ($global:LaunchArgs[1] -eq "AL2027") "First-run session was not launched"
    Assert-True (-not (Test-Path -LiteralPath $global:DownloadPath)) "Download was not cleaned up after session failure"

    Write-Host "Installer tests passed"
}
finally {
    $env:PROCESSOR_ARCHITECTURE = $originalArchitecture
    $global:LASTEXITCODE = $originalExitCode
}
