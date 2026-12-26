#requires -Version 7.0
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$PlayerArchive,
    [string]$Version = '1.3.2',
    [string]$ReleaseNotes = '同梱の PCRPlayer 0.27.2 で、表示倍率の異なる画面に移動すると最小化ボタンが消える不具合を修正しました。配信の受信処理を軽量化し、応答がない接続の再試行と起動直後の終了処理を修正しました。',
    [string]$WorkDirectory = '',
    [string]$ReleaseDirectory = '',
    [switch]$SkipBuild,
    [switch]$Publish
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'release-updater-artifacts.ps1')
. (Join-Path $PSScriptRoot 'release-player-source-assets.ps1')
$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$desktopRoot = Join-Path $repoRoot 'crates/peercast-desktop'
$tauriPath = Join-Path $desktopRoot 'tauri.conf.json'
$cargoPath = Join-Path $desktopRoot 'Cargo.toml'
$tauri = Get-Content -LiteralPath $tauriPath -Raw | ConvertFrom-Json
$cargoText = Get-Content -LiteralPath $cargoPath -Raw
if ($cargoText -notmatch '(?ms)^\[package\].*?^version\s*=\s*"([^"]+)"') { throw 'Desktop Cargo version could not be read.' }
$cargoVersion = $Matches[1]
if ([string]$tauri.version -cne $Version -or $cargoVersion -cne $Version) {
    throw "Version mismatch: requested=$Version, tauri=$($tauri.version), cargo=$cargoVersion"
}

$workRoot = if ([string]::IsNullOrWhiteSpace($WorkDirectory)) {
    Join-Path $repoRoot "target/release-$Version"
} else {
    [IO.Path]::GetFullPath($WorkDirectory)
}
$releaseRoot = if ([string]::IsNullOrWhiteSpace($ReleaseDirectory)) {
    Join-Path $repoRoot "target/github-release-v$Version"
} else {
    [IO.Path]::GetFullPath($ReleaseDirectory)
}
$bundleInstaller = Join-Path $repoRoot "target/release/bundle/nsis/PeerCast RS_${Version}_x64-setup.exe"
$bundleSignature = "$bundleInstaller.sig"
$installerName = "PeerCastRS_${Version}_x64-setup.exe"
$zipName = "PeerCastRS-${Version}-windows-x64-installer.7z"
$installerAsset = Join-Path $releaseRoot $installerName
$zipAsset = Join-Path $releaseRoot $zipName
$licenseRoot = Join-Path $releaseRoot 'zip-root/licenses'

if (-not $SkipBuild) {
    & node (Join-Path $desktopRoot 'icons/scripts/generate_nsis_branding.cjs')
    if ($LASTEXITCODE -ne 0) { throw 'Installer branding generation failed.' }
    & (Join-Path $PSScriptRoot 'build-installer.ps1') -PlayerArchive $PlayerArchive -Version $Version -WorkDirectory $workRoot
    if ($LASTEXITCODE -ne 0) { throw 'Installer build failed.' }
    & (Join-Path $PSScriptRoot 'package-release-assets.ps1') `
        -InstallerPath $bundleInstaller `
        -PackageStage (Join-Path $workRoot 'package-stage') `
        -OutputDirectory $releaseRoot `
        -Version $Version
    if ($LASTEXITCODE -ne 0) { throw 'Release packaging failed.' }
}

foreach ($path in @($bundleInstaller, $bundleSignature, $installerAsset, $zipAsset, "$installerAsset.sha256", "$zipAsset.sha256")) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Release artifact is missing: $path" }
}
$signature = (Get-Content -LiteralPath $bundleSignature -Raw).Trim()
$null = Assert-UpdaterSignatureVersion -SignatureText $signature -ExpectedVersion $Version
$renamedSignature = "$installerAsset.sig"
Copy-Item -LiteralPath $bundleSignature -Destination $renamedSignature -Force

$dedicatedBucket = 'peercast-rs-downloads'
$dedicatedBase = 'https://peercast-rs-downloads.fourgetkun.com'
$legacyRtBucket = 'peercast-rt-downloads'
$legacyRtBase = 'https://peercast-rt-downloads.fourgetkun.com'
$legacyMisakaBucket = 'misaka-downloads'
$legacyMisakaBase = 'https://downloads.misaka.fourgetkun.com'

$dedicatedArtifactKey = "releases/$Version/$installerName"
$legacyRtArtifactKey = "releases/$Version/$installerName"
$legacyMisakaArtifactKey = "peercast-rt/releases/$Version/$installerName"

$dedicatedVersionedKey = "updates/windows-x64/PeerCastRS_$Version.json"
$legacyRtVersionedKey = "updates/windows-x64/PeerCastRS_$Version.json"
$legacyMisakaVersionedKey = "peercast-rt/updates/windows-x64/PeerCastRS_$Version.json"

$dedicatedLatestKey = 'updates/stable/windows-x64/latest.json'
$legacyRtLatestKey = 'updates/stable/windows-x64/latest.json'
$legacyMisakaLatestKey = 'peercast-rt/updates/stable/windows-x64/latest.json'

$dedicatedManifestPath = Join-Path $releaseRoot "PeerCastRS_${Version}_updater.json"
$legacyRtManifestPath = Join-Path $releaseRoot "PeerCastRS_${Version}_legacy-rt-updater.json"
$legacyMisakaManifestPath = Join-Path $releaseRoot "PeerCastRS_${Version}_legacy-misaka-updater.json"
$dedicatedLatestPath = Join-Path $releaseRoot 'latest.json'
$legacyRtLatestPath = Join-Path $releaseRoot 'latest-legacy-rt.json'
$legacyMisakaLatestPath = Join-Path $releaseRoot 'latest-legacy-misaka.json'
$publishedAt = [DateTime]::UtcNow.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", [Globalization.CultureInfo]::InvariantCulture)

function Write-UpdaterManifest([string]$Path, [string]$ArtifactUrl) {
    [ordered]@{
        version = $Version
        notes = $ReleaseNotes
        pub_date = $publishedAt
        platforms = [ordered]@{
            'windows-x86_64' = [ordered]@{ url = $ArtifactUrl; signature = $signature }
        }
    } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $Path -Encoding utf8
}

Write-UpdaterManifest $dedicatedManifestPath "$dedicatedBase/$dedicatedArtifactKey"
Write-UpdaterManifest $legacyRtManifestPath "$legacyRtBase/$legacyRtArtifactKey"
Write-UpdaterManifest $legacyMisakaManifestPath "$legacyMisakaBase/$legacyMisakaArtifactKey"
Copy-Item -LiteralPath $dedicatedManifestPath -Destination $dedicatedLatestPath -Force
Copy-Item -LiteralPath $legacyRtManifestPath -Destination $legacyRtLatestPath -Force
Copy-Item -LiteralPath $legacyMisakaManifestPath -Destination $legacyMisakaLatestPath -Force

$installerHash = (Get-FileHash -LiteralPath $installerAsset -Algorithm SHA256).Hash.ToLowerInvariant()
$zipHash = (Get-FileHash -LiteralPath $zipAsset -Algorithm SHA256).Hash.ToLowerInvariant()
Write-Output "Version: $Version"
Write-Output "Installer: $installerAsset"
Write-Output "Installer SHA256: $installerHash"
Write-Output "7z: $zipAsset"
Write-Output "7z SHA256: $zipHash"
Write-Output "Updater signature version: $Version"
if (-not $Publish) {
    Write-Output 'Dry run complete. No remote objects were changed.'
    return
}

$wrangler = 'C:\Github\fourgetkun-hub\node_modules\wrangler\bin\wrangler.js'
if (-not (Test-Path -LiteralPath $wrangler -PathType Leaf)) { throw "Project Wrangler is missing: $wrangler" }
$node = Get-Command node.exe -CommandType Application -ErrorAction Stop | Select-Object -First 1 -ExpandProperty Source
$credentialNames = @('CLOUDFLARE_API_TOKEN', 'CLOUDFLARE_API_KEY', 'CF_API_TOKEN', 'CF_API_KEY')

function Invoke-WranglerPut([string]$Bucket, [string]$Key, [string]$File, [string]$ContentType, [string]$CacheControl = '') {
    $saved = @{}
    foreach ($name in $credentialNames) {
        $saved[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
        Remove-Item "Env:$name" -ErrorAction SilentlyContinue
    }
    try {
        $arguments = @('r2', 'object', 'put', "$Bucket/$Key", "--file=$File", '--remote', "--content-type=$ContentType")
        if ($CacheControl) { $arguments += "--cache-control=$CacheControl" }
        $output = & $node $wrangler @arguments 2>&1
        $exit = $LASTEXITCODE
    }
    finally {
        foreach ($name in $credentialNames) { [Environment]::SetEnvironmentVariable($name, $saved[$name], 'Process') }
    }
    if ($exit -ne 0) {
        $safe = ($output | ForEach-Object { [string]$_ -replace '(?i)(api[_ -]?token|authorization|bearer)\s*[:=]?\s*\S+', '$1 [redacted]' }) -join [Environment]::NewLine
        throw "R2 upload failed for $Bucket/$Key (exit $exit): $safe"
    }
    Write-Output "Uploaded: r2://$Bucket/$Key"
}

function Test-PublicObject([string]$Url, [string]$File, [string]$ContentType) {
    $temporary = Join-Path ([IO.Path]::GetTempPath()) ([Guid]::NewGuid().ToString('N') + '.bin')
    try {
        $verifyUrl = "${Url}?release-check=$([Guid]::NewGuid().ToString('N'))"
        $response = Invoke-WebRequest -Uri $verifyUrl -OutFile $temporary -PassThru -HttpVersion 2.0 -TimeoutSec 120 -SkipHttpErrorCheck
        if ([int]$response.StatusCode -lt 200 -or [int]$response.StatusCode -ge 300) { throw "Public object returned HTTP $([int]$response.StatusCode): $Url" }
        $expected = Get-Item -LiteralPath $File
        $actual = Get-Item -LiteralPath $temporary
        $expectedHash = (Get-FileHash -LiteralPath $File -Algorithm SHA256).Hash
        $actualHash = (Get-FileHash -LiteralPath $temporary -Algorithm SHA256).Hash
        if ($expected.Length -ne $actual.Length -or $expectedHash -ne $actualHash) { throw "Public object content mismatch: $Url" }
        if ($response.Headers['Content-Type'] -notlike "$($ContentType.Split(';')[0])*") { throw "Unexpected Content-Type for ${Url}: $($response.Headers['Content-Type'])" }
        Write-Output "Verified HTTP/$($response.BaseResponse.Version) $([int]$response.StatusCode): $Url"
    }
    finally { Remove-Item -LiteralPath $temporary -Force -ErrorAction SilentlyContinue }
}

$immutable = @(
    @{ Bucket=$dedicatedBucket; Base=$dedicatedBase; Key=$dedicatedArtifactKey; File=$installerAsset; Type='application/octet-stream' },
    @{ Bucket=$dedicatedBucket; Base=$dedicatedBase; Key="$dedicatedArtifactKey.sig"; File=$renamedSignature; Type='text/plain; charset=utf-8' },
    @{ Bucket=$dedicatedBucket; Base=$dedicatedBase; Key="releases/$Version/$zipName"; File=$zipAsset; Type='application/x-7z-compressed' },
    @{ Bucket=$dedicatedBucket; Base=$dedicatedBase; Key="releases/$Version/$installerName.sha256"; File="$installerAsset.sha256"; Type='text/plain; charset=utf-8' },
    @{ Bucket=$dedicatedBucket; Base=$dedicatedBase; Key="releases/$Version/$zipName.sha256"; File="$zipAsset.sha256"; Type='text/plain; charset=utf-8' },
    @{ Bucket=$dedicatedBucket; Base=$dedicatedBase; Key=$dedicatedVersionedKey; File=$dedicatedManifestPath; Type='application/json' },
    @{ Bucket=$dedicatedBucket; Base=$dedicatedBase; Key='licenses/LICENSE-GPL-3.0.txt'; File=(Join-Path $licenseRoot 'LICENSE-GPL-3.0.txt'); Type='text/plain; charset=utf-8' },
    @{ Bucket=$dedicatedBucket; Base=$dedicatedBase; Key='licenses/LICENSE_AUDIT.md'; File=(Join-Path $licenseRoot 'LICENSE_AUDIT.md'); Type='text/markdown; charset=utf-8' },
    @{ Bucket=$dedicatedBucket; Base=$dedicatedBase; Key='licenses/PCRPlayer-LICENSE.txt'; File=(Join-Path $licenseRoot 'PCRPlayer-LICENSE.txt'); Type='text/plain; charset=utf-8' },
    @{ Bucket=$dedicatedBucket; Base=$dedicatedBase; Key='licenses/NotoSansJP-OFL.txt'; File=(Join-Path $licenseRoot 'NotoSansJP-OFL.txt'); Type='text/plain; charset=utf-8' },
    @{ Bucket=$dedicatedBucket; Base=$dedicatedBase; Key='licenses/Tabler-Icons-MIT.txt'; File=(Join-Path $licenseRoot 'Tabler-Icons-MIT.txt'); Type='text/plain; charset=utf-8' },
    # Legacy PeerCast RT updater bridge
    @{ Bucket=$legacyRtBucket; Base=$legacyRtBase; Key=$legacyRtArtifactKey; File=$installerAsset; Type='application/octet-stream' },
    @{ Bucket=$legacyRtBucket; Base=$legacyRtBase; Key="$legacyRtArtifactKey.sig"; File=$renamedSignature; Type='text/plain; charset=utf-8' },
    @{ Bucket=$legacyRtBucket; Base=$legacyRtBase; Key=$legacyRtVersionedKey; File=$legacyRtManifestPath; Type='application/json' },
    # Legacy misaka-downloads updater bridge
    @{ Bucket=$legacyMisakaBucket; Base=$legacyMisakaBase; Key=$legacyMisakaArtifactKey; File=$installerAsset; Type='application/octet-stream' },
    @{ Bucket=$legacyMisakaBucket; Base=$legacyMisakaBase; Key="$legacyMisakaArtifactKey.sig"; File=$renamedSignature; Type='text/plain; charset=utf-8' },
    @{ Bucket=$legacyMisakaBucket; Base=$legacyMisakaBase; Key=$legacyMisakaVersionedKey; File=$legacyMisakaManifestPath; Type='application/json' }
)

$ytSpec = Get-Content -LiteralPath (Join-Path $repoRoot 'tools/yt-dlp/lock.json') -Raw | ConvertFrom-Json
$ytSourceName = "yt-dlp-$($ytSpec.version)-sources.7z"
$ytSourceFile = Join-Path $repoRoot "target/youtube-helper/$ytSourceName"
foreach ($source in @(@{File=$ytSourceFile;Name=$ytSourceName;Type='application/x-7z-compressed'}, @{File="$ytSourceFile.sha256";Name="$ytSourceName.sha256";Type='text/plain; charset=utf-8'})) {
    if (-not (Test-Path -LiteralPath $source.File)) { throw "Missing yt-dlp source asset: $($source.File)" }
    $immutable += @{Bucket=$dedicatedBucket;Base=$dedicatedBase;Key="releases/$Version/$($source.Name)";File=$source.File;Type=$source.Type}
}
foreach ($notice in Get-ChildItem -LiteralPath (Join-Path $licenseRoot 'yt-dlp') -File) {
    $noticeType = if ($notice.Extension -eq '.json') { 'application/json' } else { 'text/plain; charset=utf-8' }
    $immutable += @{Bucket=$dedicatedBucket;Base=$dedicatedBase;Key="releases/$Version/licenses/yt-dlp/$($notice.Name)";File=$notice.FullName;Type=$noticeType}
}

$immutable += @(Get-PeerCastPlayerSourceAssets -RepoRoot $repoRoot -Version $Version -WorkRoot $workRoot -LicenseRoot $licenseRoot -PublicBase $dedicatedBase -Bucket $dedicatedBucket)
foreach ($item in $immutable) {
    if (-not (Test-Path -LiteralPath $item.File -PathType Leaf) -or (Get-Item -LiteralPath $item.File).Length -eq 0) {
        throw "Missing or empty release input: $($item.File)"
    }
}

foreach ($item in $immutable) { Invoke-WranglerPut $item.Bucket $item.Key $item.File $item.Type }
foreach ($item in $immutable) { Test-PublicObject "$($item.Base)/$($item.Key)" $item.File $item.Type }

# Mutable stable pointers are switched only after every immutable object is verified.
Invoke-WranglerPut $dedicatedBucket $dedicatedLatestKey $dedicatedLatestPath 'application/json' 'no-store'
Invoke-WranglerPut $legacyRtBucket $legacyRtLatestKey $legacyRtLatestPath 'application/json' 'no-store'
Invoke-WranglerPut $legacyMisakaBucket $legacyMisakaLatestKey $legacyMisakaLatestPath 'application/json' 'no-store'
Test-PublicObject "$dedicatedBase/$dedicatedLatestKey" $dedicatedLatestPath 'application/json'
Test-PublicObject "$legacyRtBase/$legacyRtLatestKey" $legacyRtLatestPath 'application/json'
Test-PublicObject "$legacyMisakaBase/$legacyMisakaLatestKey" $legacyMisakaLatestPath 'application/json'
Write-Output 'R2 publication completed; all stable pointers (RS, legacy RT, legacy misaka) were verified last over HTTP/2.'
