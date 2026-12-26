param([Parameter(Mandatory = $true)][string]$Notes)

$ErrorActionPreference = 'Stop'
$repository = 'realsuraj/promoter_app'
$fingerprint = '898bb8299679708084fce0b85e35440ad6bc29554486890a3581eb1cd8a8c3b6'

function Get-ReleaseAssets([long]$ReleaseId) {
    $entries = gh api --paginate "repos/$repository/releases/$ReleaseId/assets?per_page=100" --jq '.[] | {name, state, digest}'
    if ($LASTEXITCODE -ne 0) { throw 'Could not check uploaded release assets.' }
    foreach ($entry in $entries) { $entry | ConvertFrom-Json }
}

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
    # Only the latest published APK gets an incremental patch. Older builds use the full APK.
    if ($latest) {
        $baseTag = $latest
        if ($baseTag -notmatch '^v\d+\.\d+\.\d+\+([1-9]\d*)$' -or [long]$Matches[1] -ge $build) {
            throw "Invalid incremental update base: $baseTag."
        }
        $baseBuild = $Matches[1]
        # Use the release listing and match the tag in PowerShell. This avoids URL encoding
        # of the build-number separator (+) and nested quotes in native-command arguments.
        $previousAssets = gh api --paginate "repos/$repository/releases?per_page=100" --jq '.[] | select(.draft == false and .prerelease == false) | .tag_name as $tag | .assets[] | [$tag, .name, .digest] | @tsv'
        if ($LASTEXITCODE -ne 0) { throw "Could not discover the APK for $baseTag." }
        $digest = $null
        foreach ($entry in $previousAssets) {
            $assetTag, $assetName, $assetDigest = $entry -split "`t", 3
            if ($assetTag -eq $baseTag -and $assetName -eq 'Promoter-Presence.apk') {
                $digest = $assetDigest
                break
            }
        }
        if ($digest -notmatch '^sha256:([a-f0-9]{64})$') { throw "Missing APK checksum for $baseTag." }
        $baseHash = $Matches[1]
        $patchDirectory = 'build/promoter-release'
        New-Item -ItemType Directory -Path $patchDirectory -Force | Out-Null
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

    # Keep the update private until every required asset has been uploaded and verified.
    $releaseEntries = gh api --paginate "repos/$repository/releases?per_page=100" --jq '.[] | {id, tag_name, draft, target_commitish}'
    if ($LASTEXITCODE -ne 0) { throw 'Could not check for an existing release draft.' }
    $release = $releaseEntries | ForEach-Object { $_ | ConvertFrom-Json } | Where-Object { $_.tag_name -eq $tag }
    if ($release -and !$release.draft) { throw "Release $tag has already been published." }
    if (!$release) {
        $created = gh release create $tag --repo $repository --target $commit --draft --title "Promoter UDI $versionName" --notes $Notes
        if ($LASTEXITCODE -ne 0) { throw 'Could not create the GitHub release draft. Rerun to resume.' }
        $releaseEntries = gh api --paginate "repos/$repository/releases?per_page=100" --jq '.[] | {id, tag_name, draft, target_commitish}'
        if ($LASTEXITCODE -ne 0) { throw 'Could not locate the new release draft. Rerun to resume.' }
        $release = $releaseEntries | ForEach-Object { $_ | ConvertFrom-Json } | Where-Object { $_.tag_name -eq $tag }
    }
    if (!$release -or !$release.draft) { throw "Could not locate draft release $tag." }

    # A retry may follow a commit that fixes the publishing script itself.
    $remoteTag = git ls-remote "https://github.com/$repository.git" "refs/tags/$tag" "refs/tags/$tag^{}"
    if ($LASTEXITCODE -ne 0) { throw 'Could not verify the release tag.' }
    if ($remoteTag -and (($remoteTag | Select-Object -Last 1) -split '\s+')[0] -ne $commit) {
        throw "The existing Git tag $tag points to a different commit."
    }
    if ($release.target_commitish -ne $commit) {
        gh release edit $tag --repo $repository --target $commit --title "Promoter UDI $versionName" --notes $Notes
        if ($LASTEXITCODE -ne 0) { throw 'Could not update the release draft target.' }
    }

    $expectedAssets = @{}
    foreach ($file in $assets) {
        $name = Split-Path $file -Leaf
        $hash = (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash.ToLowerInvariant()
        $expectedAssets[$name] = "sha256:$hash"
        $verified = $false
        for ($attempt = 1; $attempt -le 5; $attempt++) {
            $uploaded = @(Get-ReleaseAssets $release.id | Where-Object { $_.name -eq $name })
            if ($uploaded.Count -eq 1 -and $uploaded[0].state -eq 'uploaded' -and $uploaded[0].digest -eq $expectedAssets[$name]) {
                Write-Host "Verified existing asset $name"
                $verified = $true
                break
            }
            Write-Host "Uploading $name (attempt $attempt of 5)"
            gh release upload $tag $file --repo $repository --clobber
            $uploadExitCode = $LASTEXITCODE
            $uploaded = @(Get-ReleaseAssets $release.id | Where-Object { $_.name -eq $name })
            if ($uploaded.Count -eq 1 -and $uploaded[0].state -eq 'uploaded' -and $uploaded[0].digest -eq $expectedAssets[$name]) {
                $verified = $true
                break
            }
            if ($attempt -lt 5) {
                Write-Warning "Upload of $name was not verified (exit $uploadExitCode). Retrying shortly."
                Start-Sleep -Seconds (5 * $attempt)
            }
        }
        if (!$verified) { throw "Could not verify $name after 5 attempts. Release $tag remains a draft. Rerun to resume." }
    }

    $uploaded = @(Get-ReleaseAssets $release.id)
    $stalePatches = @($uploaded | Where-Object { $_.name -like 'Promoter-Presence-from-*.patch' -and !$expectedAssets.ContainsKey($_.name) })
    if ($stalePatches.Count -gt 0) {
        $isDraft = gh api "repos/$repository/releases/$($release.id)" --jq '.draft'
        if ($LASTEXITCODE -ne 0 -or $isDraft -ne 'true') { throw 'Obsolete patches can only be removed from a draft release.' }
    }
    foreach ($stalePatch in $stalePatches) {
        Write-Host "Removing obsolete patch from draft: $($stalePatch.name)"
        gh release delete-asset $tag $stalePatch.name --repo $repository --yes
        if ($LASTEXITCODE -ne 0) { throw "Could not remove obsolete draft patch $($stalePatch.name)." }
    }
    $uploaded = @(Get-ReleaseAssets $release.id)
    if ($uploaded | Where-Object { $_.name -like 'Promoter-Presence-from-*.patch' -and !$expectedAssets.ContainsKey($_.name) }) {
        throw 'The release draft still contains obsolete patches.'
    }
    foreach ($name in $expectedAssets.Keys) {
        if (!($uploaded | Where-Object { $_.name -eq $name -and $_.state -eq 'uploaded' -and $_.digest -eq $expectedAssets[$name] })) {
            throw "Release draft is missing a verified asset: $name."
        }
    }
    gh release edit $tag --repo $repository --draft=false --latest
    if ($LASTEXITCODE -ne 0) { throw 'GitHub release publication failed. Check the release status before retrying.' }
} finally {
    Pop-Location
}
