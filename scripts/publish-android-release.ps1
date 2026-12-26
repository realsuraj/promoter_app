param([Parameter(Mandatory = $true)][string]$Notes)

$ErrorActionPreference = 'Stop'
$repository = 'realsuraj/promoter_app'
$fingerprint = '898bb8299679708084fce0b85e35440ad6bc29554486890a3581eb1cd8a8c3b6'

Push-Location (Join-Path $PSScriptRoot '..')
try {
    $version = Select-String -LiteralPath pubspec.yaml -Pattern '^version: (\d+\.\d+\.\d+)\+([1-9]\d*)$'
    if (!$version) { throw 'Set the version in pubspec.yaml to MAJOR.MINOR.PATCH+BUILD.' }
    $versionName = $version.Matches[0].Groups[1].Value
    $build = [long]$version.Matches[0].Groups[2].Value
    if ($build -gt 2100000000) { throw 'The Android build number exceeds 2100000000.' }
    $tag = "v$versionName+$build"

    $workingTree = git status --porcelain
    if ($LASTEXITCODE -ne 0 -or $workingTree) { throw 'Commit all changes before publishing.' }
    $commit = git rev-parse HEAD
    if ($LASTEXITCODE -ne 0) { throw 'Could not identify the release commit.' }
    $remoteBranch = git ls-remote "https://github.com/$repository.git" refs/heads/main
    if ($LASTEXITCODE -ne 0 -or $commit -ne ($remoteBranch -split '\s+')[0]) {
        throw 'Push the release commit to GitHub main before publishing.'
    }

    $latest = gh release list --repo $repository --json tagName,isLatest --jq '.[] | select(.isLatest) | .tagName'
    if ($LASTEXITCODE -ne 0) { throw 'Could not check the latest GitHub release.' }
    if ($latest -and ($latest -notmatch '^v\d+\.\d+\.\d+\+([1-9]\d*)$' -or $build -le [long]$Matches[1])) {
        throw "The Android build number must be higher than the latest release ($latest)."
    }

    $sdk = $env:ANDROID_HOME
    if (!$sdk) { $sdk = $env:ANDROID_SDK_ROOT }
    if (!$sdk) { $sdk = Join-Path $env:LOCALAPPDATA 'Android/Sdk' }
    $buildTools = Get-ChildItem -LiteralPath (Join-Path $sdk 'build-tools') -Directory |
        Where-Object { $_.Name -match '^\d+\.\d+\.\d+$' } |
        Sort-Object { [version]$_.Name } -Descending |
        Select-Object -First 1
    if (!$buildTools) { throw 'Android SDK Build-Tools are required.' }

    flutter build apk --release
    if ($LASTEXITCODE -ne 0) { throw 'The Android release build failed.' }
    $apk = 'build/app/outputs/flutter-apk/app-release.apk'
    $certificates = & (Join-Path $buildTools.FullName 'apksigner.bat') verify --print-certs $apk
    $verificationExitCode = $LASTEXITCODE
    $signerFingerprints = @($certificates | ForEach-Object {
        if ($_ -match '^\s*(?:Signer #\d+|V\d+(?:\.\d+)? Signer(?: #\d+)?):? certificate SHA-256 digest:\s*([0-9a-f]{64})\s*$') {
            $Matches[1]
        }
    } | Sort-Object -Unique)
    if ($verificationExitCode -ne 0 -or $signerFingerprints.Count -ne 1 -or $signerFingerprints[0] -ne $fingerprint) {
        throw 'The APK must use the existing Promoter Presence signing key.'
    }
    $metadata = & (Join-Path $buildTools.FullName 'aapt.exe') dump badging $apk
    $expected = "package: name='com.example.promoter_kiosk' versionCode='$build' versionName='$versionName' "
    if ($LASTEXITCODE -ne 0 -or !($metadata | Where-Object { $_.StartsWith($expected) }) -or $metadata -contains 'application-debuggable') {
        throw 'The APK package, version or build mode does not match the release.'
    }

    $asset = Join-Path (Split-Path $apk) 'Promoter-Presence.apk'
    Copy-Item -LiteralPath $apk -Destination $asset -Force
    $assets = @($asset)
    $previousReleases = gh api --paginate "repos/$repository/releases?per_page=100" --jq '.[] | select(.draft == false and .prerelease == false) | .tag_name as $tag | .assets[] | [$tag, .name, .digest] | @tsv'
    if ($LASTEXITCODE -ne 0) { throw 'Could not discover previous APKs for incremental updates.' }

    $patchDirectory = 'build/promoter-release'
    New-Item -ItemType Directory -Path $patchDirectory -Force | Out-Null
    foreach ($entry in $previousReleases) {
        $baseTag, $assetName, $digest = $entry -split "`t", 3
        if ($assetName -ne 'Promoter-Presence.apk') { continue }
        if ($baseTag -notmatch '^v\d+\.\d+\.\d+\+([1-9]\d*)$' -or [long]$Matches[1] -ge $build) { continue }
        $baseBuild = $Matches[1]
        if ($digest -notmatch '^sha256:([a-f0-9]{64})$') { throw "Missing APK checksum for $baseTag." }
        $baseHash = $Matches[1]
        $baseApk = Join-Path $patchDirectory "$baseTag.apk"
        if (!(Test-Path -LiteralPath $baseApk) -or (Get-FileHash -LiteralPath $baseApk).Hash -ne $baseHash) {
            gh release download $baseTag --repo $repository --pattern 'Promoter-Presence.apk' --output $baseApk --clobber
            if ($LASTEXITCODE -ne 0 -or (Get-FileHash -LiteralPath $baseApk).Hash -ne $baseHash) {
                throw "Could not verify the previous APK for $baseTag."
            }
        }

        $patch = Join-Path $patchDirectory "Promoter-Presence-from-$baseBuild-$baseHash.patch"
        dart scripts/create-android-patch.dart $baseApk $asset $patch
        if ($LASTEXITCODE -ne 0) { throw "Could not create the APK patch for $baseTag." }
        if ((Get-Item -LiteralPath $patch).Length -lt (Get-Item -LiteralPath $asset).Length) {
            $assets += $patch
        }
    }

    gh release create $tag @assets --repo $repository --target $commit --latest --title "Promoter UDI $versionName" --notes $Notes
    if ($LASTEXITCODE -ne 0) { throw 'GitHub release publication failed.' }
} finally {
    Pop-Location
}
