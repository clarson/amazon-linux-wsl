param (
    [string]$DistroName = "AL2023",
    [ValidateSet(1, 2)]
    [int]$WslVersion = 2,
    [ValidateSet("AL2023", "AL2027")]
    [string]$Distro = "AL2023"
)

if (-not $PSBoundParameters.ContainsKey("DistroName")) {
    $DistroName = $Distro
}

switch ($Env:PROCESSOR_ARCHITECTURE) {
    "ARM64" { $Arch = "arm64" }
    "AMD64" { $Arch = "x86_64" }
    default { throw "Cannot determine processor architecture from $Env:PROCESSOR_ARCHITECTURE" }
}

wsl -d "$DistroName" -e true | Out-Null
if ($LASTEXITCODE -eq 0) {
    throw "$DistroName is already used by another install. Use -DistroName <name>."
}

$api = "https://api.github.com/repos/clarson/amazon-linux-wsl/releases"
$headers = @{ "User-Agent" = "amazon-linux-wsl-installer"; "Accept" = "application/vnd.github+json" }
$releasePattern = "^$Distro\.(\d+)\.(\d+)\.(\d+)(-Preview)?$"
$stableRelease = $null
$previewRelease = $null
$stableVersion = $null
$previewVersion = $null
$page = 1

do {
    try {
        $response = Invoke-RestMethod -Uri "${api}?per_page=100&page=$page" -Headers $headers -ErrorAction Stop
    }
    catch {
        throw "Cannot retrieve GitHub releases for ${Distro}: $($_.Exception.Message)"
    }
    $releases = if ($null -eq $response) { @() } else { @($response) }
    foreach ($release in $releases) {
        if ($release.draft -or $release.tag_name -notmatch $releasePattern) {
            continue
        }
        $version = [version]($release.tag_name -replace "^AL", "" -replace "-Preview$", "")
        $hasPreviewTag = $release.tag_name -like "*-Preview"
        if ($release.prerelease -and $hasPreviewTag) {
            if ($null -eq $previewVersion -or $version -gt $previewVersion) {
                $previewRelease = $release
                $previewVersion = $version
            }
        }
        elseif (-not $release.prerelease -and -not $hasPreviewTag) {
            if ($null -eq $stableVersion -or $version -gt $stableVersion) {
                $stableRelease = $release
                $stableVersion = $version
            }
        }
    }
    $page++
} while ($releases.Count -eq 100)

if ($null -ne $stableRelease) {
    $release = $stableRelease
    $assetName = "$Distro-$Arch.wsl"
}
elseif ($null -ne $previewRelease) {
    $release = $previewRelease
    $assetName = "$Distro-Preview-$Arch.wsl"
    Write-Warning "Installing $Distro preview $($release.tag_name); preview releases are intended for testing."
}
else {
    throw "No published $Distro release was found."
}

$assets = @($release.assets | Where-Object { $_.name -eq $assetName -and $_.state -eq "uploaded" })
if ($assets.Count -ne 1 -or -not $assets[0].browser_download_url) {
    throw "Release $($release.tag_name) does not contain the expected $assetName asset."
}

$downloadPath = Join-Path ([System.IO.Path]::GetTempPath()) ([System.IO.Path]::GetRandomFileName() + ".wsl")
try {
    $ProgressPreference = 'SilentlyContinue'
    try {
        Invoke-WebRequest -Uri $assets[0].browser_download_url -OutFile $downloadPath -UseBasicParsing -ErrorAction Stop
    }
    catch {
        throw "Cannot download ${assetName}: $($_.Exception.Message)"
    }
    if (-not (Test-Path -LiteralPath $downloadPath -PathType Leaf)) {
        throw "Download did not create $downloadPath."
    }

    if ($Arch -eq "arm64" -and $WslVersion -eq 1) {
        Write-Warning "WSL 1 on ARM64 may not expose the CPU features required by $Distro's glibc. If installation or startup fails with a CPU-feature error, use WSL 2 instead (-WslVersion 2)."
    }

    wsl --install --from-file "$downloadPath" --name "$DistroName" --version $WslVersion --no-launch
    if ($LASTEXITCODE -ne 0) {
        throw "WSL installation failed with exit code $LASTEXITCODE."
    }
    Write-Host "Installed $DistroName. Starting the first-run session..."
    wsl -d "$DistroName"
    if ($LASTEXITCODE -ne 0) {
        throw "WSL installed $DistroName, but the first-run session exited with code $LASTEXITCODE. This may indicate incomplete setup or the exit status of a command in the session."
    }
}
finally {
    if (Test-Path -LiteralPath $downloadPath) {
        Remove-Item -LiteralPath $downloadPath -Force
    }
}
