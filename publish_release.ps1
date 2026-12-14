# publish_release.ps1
param(
    [ValidateSet("internal", "alpha", "beta", "production")]
    [string]$Track = "beta",
    [switch]$PreRelease,
    [switch]$SkipBuild,
    [switch]$SkipGit,
    [switch]$SkipGitHub,
    [switch]$SkipPlayStore,
    [string]$ServiceAccountJson = "",
    [string]$ReleaseNotes = ""
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

# Ensure Git and GitHub CLI are on PATH if installed in standard locations
foreach ($extraDir in @("C:\Program Files\Git\cmd", "C:\Program Files\GitHub CLI")) {
    if ((Test-Path $extraDir) -and ($env:PATH -notlike "*$extraDir*")) {
        $env:PATH = "$extraDir;$env:PATH"
    }
}

$BulletChar = [char]0x2022
$EllipsisChar = [char]0x2026
$Utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$RepoRoot = if ($PSScriptRoot) { $PSScriptRoot } else { (Get-Location).Path }

$PackageName = "page.puzzak.tgcrawl"
$GitHubRepo = "Puzzaks/TGCrawl"
$DefaultBranch = "master"

function Write-Step {
    param([string]$Message)
    Write-Host ""
    Write-Host "==> $Message" -ForegroundColor Cyan
}

function Resolve-Executable {
    param(
        [string]$Name,
        [string[]]$FallbackPaths = @()
    )
    $cmd = Get-Command $Name -ErrorAction SilentlyContinue
    if ($cmd) {
        return $cmd.Source
    }
    foreach ($candidate in $FallbackPaths) {
        if (-not [string]::IsNullOrWhiteSpace($candidate) -and (Test-Path $candidate)) {
            return (Resolve-Path $candidate).Path
        }
    }
    return $null
}

function ConvertTo-Base64Url {
    param([byte[]]$Bytes)
    $b64 = [Convert]::ToBase64String($Bytes)
    return $b64.TrimEnd('=').Replace('+', '-').Replace('/', '_')
}

function Read-Asn1Length {
    param(
        [byte[]]$Data,
        [ref]$Offset
    )
    $first = [int]$Data[$Offset.Value]
    $Offset.Value++
    if (($first -band 0x80) -eq 0) {
        return $first
    }
    $numBytes = $first -band 0x7F
    if ($numBytes -le 0 -or $numBytes -gt 4) {
        throw "Unsupported ASN.1 DER length byte count: $numBytes"
    }
    $len = 0
    for ($i = 0; $i -lt $numBytes; $i++) {
        $len = ($len -shl 8) -bor [int]$Data[$Offset.Value]
        $Offset.Value++
    }
    return $len
}

function Read-Asn1Element {
    param(
        [byte[]]$Data,
        [ref]$Offset,
        [byte]$ExpectedTag
    )
    $tag = $Data[$Offset.Value]
    if ($tag -ne $ExpectedTag) {
        throw ("Unexpected ASN.1 tag 0x{0:X2}; expected 0x{1:X2}" -f $tag, $ExpectedTag)
    }
    $Offset.Value++
    $len = Read-Asn1Length -Data $Data -Offset $Offset
    $start = $Offset.Value
    $Offset.Value += $len
    $slice = New-Object byte[] $len
    [Array]::Copy($Data, $start, $slice, 0, $len)
    return $slice
}

function ConvertTo-UnsignedBigIntBytes {
    param(
        [byte[]]$Raw,
        [int]$FixedLength = 0
    )
    $idx = 0
    while ($idx -lt ($Raw.Length - 1) -and $Raw[$idx] -eq 0) {
        $idx++
    }
    $trimmedLen = $Raw.Length - $idx
    if ($FixedLength -le 0) {
        $out = New-Object byte[] $trimmedLen
        [Array]::Copy($Raw, $idx, $out, 0, $trimmedLen)
        return $out
    }
    if ($trimmedLen -gt $FixedLength) {
        throw "ASN.1 integer length ($trimmedLen) exceeds expected RSA parameter size ($FixedLength)."
    }
    $padded = New-Object byte[] $FixedLength
    [Array]::Copy($Raw, $idx, $padded, ($FixedLength - $trimmedLen), $trimmedLen)
    return $padded
}

function ConvertFrom-Pkcs8PemToRsaParameters {
    param([string]$PemText)
    $clean = $PemText -replace "-----BEGIN PRIVATE KEY-----", "" `
                      -replace "-----END PRIVATE KEY-----", "" `
                      -replace "\s+", ""
    if ([string]::IsNullOrWhiteSpace($clean)) {
        throw "Service account private_key is empty or not in PKCS#8 PEM format."
    }
    $pkcs8 = [Convert]::FromBase64String($clean)
    $offset = 0
    $outerSeq = Read-Asn1Element -Data $pkcs8 -Offset ([ref]$offset) -ExpectedTag 0x30

    $innerOffset = 0
    $null = Read-Asn1Element -Data $outerSeq -Offset ([ref]$innerOffset) -ExpectedTag 0x02 # version
    $null = Read-Asn1Element -Data $outerSeq -Offset ([ref]$innerOffset) -ExpectedTag 0x30 # algorithmIdentifier
    $rsaKeyBytes = Read-Asn1Element -Data $outerSeq -Offset ([ref]$innerOffset) -ExpectedTag 0x04 # privateKey OCTET STRING

    $rsaOffset = 0
    $rsaSeq = Read-Asn1Element -Data $rsaKeyBytes -Offset ([ref]$rsaOffset) -ExpectedTag 0x30

    $seqOffset = 0
    $null = Read-Asn1Element -Data $rsaSeq -Offset ([ref]$seqOffset) -ExpectedTag 0x02 # version
    $nRaw = Read-Asn1Element -Data $rsaSeq -Offset ([ref]$seqOffset) -ExpectedTag 0x02
    $eRaw = Read-Asn1Element -Data $rsaSeq -Offset ([ref]$seqOffset) -ExpectedTag 0x02
    $dRaw = Read-Asn1Element -Data $rsaSeq -Offset ([ref]$seqOffset) -ExpectedTag 0x02
    $pRaw = Read-Asn1Element -Data $rsaSeq -Offset ([ref]$seqOffset) -ExpectedTag 0x02
    $qRaw = Read-Asn1Element -Data $rsaSeq -Offset ([ref]$seqOffset) -ExpectedTag 0x02
    $dpRaw = Read-Asn1Element -Data $rsaSeq -Offset ([ref]$seqOffset) -ExpectedTag 0x02
    $dqRaw = Read-Asn1Element -Data $rsaSeq -Offset ([ref]$seqOffset) -ExpectedTag 0x02
    $iqRaw = Read-Asn1Element -Data $rsaSeq -Offset ([ref]$seqOffset) -ExpectedTag 0x02

    $modulus = ConvertTo-UnsignedBigIntBytes -Raw $nRaw
    $modLen = $modulus.Length
    $halfLen = [int]($modLen / 2)

    $params = New-Object System.Security.Cryptography.RSAParameters
    $params.Modulus = $modulus
    $params.Exponent = ConvertTo-UnsignedBigIntBytes -Raw $eRaw
    $params.D = ConvertTo-UnsignedBigIntBytes -Raw $dRaw -FixedLength $modLen
    $params.P = ConvertTo-UnsignedBigIntBytes -Raw $pRaw -FixedLength $halfLen
    $params.Q = ConvertTo-UnsignedBigIntBytes -Raw $qRaw -FixedLength $halfLen
    $params.DP = ConvertTo-UnsignedBigIntBytes -Raw $dpRaw -FixedLength $halfLen
    $params.DQ = ConvertTo-UnsignedBigIntBytes -Raw $dqRaw -FixedLength $halfLen
    $params.InverseQ = ConvertTo-UnsignedBigIntBytes -Raw $iqRaw -FixedLength $halfLen
    return $params
}

function Get-GooglePlayAccessToken {
    param([string]$JsonPath)
    $saJson = [System.IO.File]::ReadAllText($JsonPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
    if (-not $saJson.client_email -or -not $saJson.private_key) {
        throw "Service account JSON at '$JsonPath' is missing 'client_email' or 'private_key'."
    }
    $tokenUri = if ($saJson.token_uri) { [string]$saJson.token_uri } else { "https://oauth2.googleapis.com/token" }
    $now = [int][DateTimeOffset]::UtcNow.ToUnixTimeSeconds()

    $headerJson = '{"alg":"RS256","typ":"JWT"}'
    $claimsObj = @{
        iss   = [string]$saJson.client_email
        scope = "https://www.googleapis.com/auth/androidpublisher"
        aud   = $tokenUri
        iat   = $now
        exp   = ($now + 3600)
    }
    $claimsJson = $claimsObj | ConvertTo-Json -Compress

    $headerB64 = ConvertTo-Base64Url -Bytes ([System.Text.Encoding]::UTF8.GetBytes($headerJson))
    $claimsB64 = ConvertTo-Base64Url -Bytes ([System.Text.Encoding]::UTF8.GetBytes($claimsJson))
    $signingInput = "$headerB64.$claimsB64"

    $rsaParams = ConvertFrom-Pkcs8PemToRsaParameters -PemText ([string]$saJson.private_key)
    $rsa = [System.Security.Cryptography.RSA]::Create()
    try {
        $rsa.ImportParameters($rsaParams)
        $sigBytes = $rsa.SignData(
            [System.Text.Encoding]::UTF8.GetBytes($signingInput),
            [System.Security.Cryptography.HashAlgorithmName]::SHA256,
            [System.Security.Cryptography.RSASignaturePadding]::Pkcs1
        )
    } finally {
        $rsa.Dispose()
    }

    $sigB64 = ConvertTo-Base64Url -Bytes $sigBytes
    $jwt = "$signingInput.$sigB64"
    $formBody = "grant_type=$([Uri]::EscapeDataString('urn:ietf:params:oauth:grant-type:jwt-bearer'))&assertion=$([Uri]::EscapeDataString($jwt))"

    $tokenResp = Invoke-RestMethod -Method Post -Uri $tokenUri `
        -ContentType "application/x-www-form-urlencoded" `
        -Body $formBody
    if (-not $tokenResp.access_token) {
        throw "OAuth2 token response did not contain 'access_token'."
    }
    return [string]$tokenResp.access_token
}

function Get-HttpErrorDetail {
    param($ExceptionRecord)
    try {
        $resp = $ExceptionRecord.Exception.Response
        if ($resp) {
            $stream = $resp.GetResponseStream()
            if ($stream) {
                $reader = New-Object System.IO.StreamReader($stream)
                $body = $reader.ReadToEnd()
                $reader.Dispose()
                if (-not [string]::IsNullOrWhiteSpace($body)) {
                    return $body
                }
            }
        }
    } catch {}
    return $ExceptionRecord.Exception.Message
}

function Convert-MarkdownBulletToPlainText {
    param([string]$Text)
    $plain = $Text
    $plain = [regex]::Replace($plain, '\[([^\]]+)\]\([^)]+\)', '$1')
    $plain = $plain -replace '`([^`]+)`', '$1'
    $plain = $plain -replace '\*\*([^*]+)\*\*', '$1'
    $plain = $plain -replace '__([^_]+)__', '$1'
    $plain = $plain -replace '(?<!\w)\*([^*]+)\*(?!\w)', '$1'
    $plain = [regex]::Replace($plain, '\s+', ' ').Trim()
    return $plain
}

function Limit-AtWordBoundary {
    param(
        [string]$Text,
        [int]$MaxLength
    )
    if ($MaxLength -le 0) { return "" }
    if ($Text.Length -le $MaxLength) { return $Text }
    if ($MaxLength -le 1) { return $Text.Substring(0, $MaxLength) }
    $limit = $MaxLength - 1
    $slice = $Text.Substring(0, $limit)
    $lastSpace = $slice.LastIndexOf(' ')
    if ($lastSpace -ge [int]($limit * 0.5)) {
        $slice = $slice.Substring(0, $lastSpace)
    }
    return ($slice.TrimEnd() + $EllipsisChar)
}

function Extract-ChangelogSection {
    param(
        [string]$ChangelogPath,
        [string]$VersionName
    )
    if (-not (Test-Path $ChangelogPath)) {
        return @()
    }
    $lines = Get-Content $ChangelogPath -Encoding UTF8
    $escapedVer = [regex]::Escape($VersionName)
    $startIdx = -1

    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match "^##\s+.*\[$escapedVer\]" -or
            $lines[$i] -match "^##\s+(?:Update\s+)?v?$escapedVer\b") {
            $startIdx = $i
            break
        }
    }
    if ($startIdx -lt 0) {
        for ($i = 0; $i -lt $lines.Count; $i++) {
            if ($lines[$i] -match "^##\s+") {
                $startIdx = $i
                break
            }
        }
    }
    if ($startIdx -lt 0) {
        return @()
    }

    $sectionLines = New-Object System.Collections.Generic.List[string]
    for ($i = $startIdx; $i -lt $lines.Count; $i++) {
        if ($i -gt $startIdx -and $lines[$i] -match "^##\s+") {
            break
        }
        $sectionLines.Add($lines[$i])
    }
    while ($sectionLines.Count -gt 0 -and [string]::IsNullOrWhiteSpace($sectionLines[$sectionLines.Count - 1])) {
        $sectionLines.RemoveAt($sectionLines.Count - 1)
    }
    return ($sectionLines.ToArray())
}

function Build-PlayStoreNotes {
    param(
        [string]$CustomNotes,
        [string[]]$SectionLines,
        [string]$VersionName,
        [string]$VersionCode,
        [string]$ReleaseUrl
    )
    if (-not [string]::IsNullOrWhiteSpace($CustomNotes)) {
        $normalized = ($CustomNotes -replace "`r`n", "`n").Trim()
        if ($normalized.Length -le 500) {
            return $normalized
        }
        $SectionLines = $normalized -split "`n"
    }

    $bulletRegex = "^\s*[-*$BulletChar]\s+(.+)$"
    $bullets = New-Object System.Collections.Generic.List[string]
    foreach ($line in $SectionLines) {
        if ($line -match $bulletRegex) {
            $clean = Convert-MarkdownBulletToPlainText -Text $Matches[1]
            if (-not [string]::IsNullOrWhiteSpace($clean)) {
                $bullets.Add("$BulletChar $clean")
            }
        }
    }
    if ($bullets.Count -eq 0 -and $SectionLines.Count -gt 0) {
        foreach ($line in $SectionLines) {
            if ($line -notmatch "^#+\s+") {
                $clean = Convert-MarkdownBulletToPlainText -Text $line
                if (-not [string]::IsNullOrWhiteSpace($clean)) {
                    $bullets.Add("$BulletChar $clean")
                }
            }
        }
    }
    if ($bullets.Count -eq 0) {
        $bullets.Add("$BulletChar Release v$VersionName ($VersionCode)")
    }

    $footer = "Full notes: $ReleaseUrl"
    if ($footer.Length -ge 490) {
        $footer = $ReleaseUrl
    }
    $budget = 500 - $footer.Length - 2
    if ($budget -le 10) {
        return (Limit-AtWordBoundary -Text $ReleaseUrl -MaxLength 500)
    }

    $chosen = New-Object System.Collections.Generic.List[string]
    $usedLen = 0
    foreach ($item in $bullets) {
        $sepLen = if ($chosen.Count -gt 0) { 1 } else { 0 }
        if (($usedLen + $sepLen + $item.Length) -le $budget) {
            $chosen.Add($item)
            $usedLen += $sepLen + $item.Length
        } elseif ($chosen.Count -eq 0) {
            $chosen.Add((Limit-AtWordBoundary -Text $item -MaxLength $budget))
            break
        } else {
            break
        }
    }

    $combined = ($chosen.ToArray() -join "`n") + "`n`n" + $footer
    if ($combined.Length -gt 500) {
        $combined = Limit-AtWordBoundary -Text $combined -MaxLength 500
    }
    return $combined
}

function Resolve-ServiceAccountPath {
    param(
        [string]$ExplicitPath,
        [string]$RootDir
    )
    if (-not [string]::IsNullOrWhiteSpace($ExplicitPath)) {
        return $ExplicitPath
    }
    if (-not [string]::IsNullOrWhiteSpace($env:PLAY_SERVICE_ACCOUNT_JSON)) {
        return $env:PLAY_SERVICE_ACCOUNT_JSON
    }
    $repoCandidate = Join-Path $RootDir "android\play-service-account.json"
    if (Test-Path $repoCandidate) {
        return $repoCandidate
    }
    $siblingCandidate = Join-Path $RootDir "..\geminilocal\android\play-service-account.json"
    if (Test-Path $siblingCandidate) {
        return (Resolve-Path $siblingCandidate).Path
    }
    return $repoCandidate
}

function Show-PlayConsoleSetupInstructions {
    param([string]$DefaultPath)
    Write-Host ""
    Write-Host "Google Play Console Service Account Setup:" -ForegroundColor Yellow
    Write-Host "  1. Open Google Cloud Console -> IAM & Admin -> Service Accounts and create a Service Account."
    Write-Host "  2. Create a JSON key for that Service Account and download it."
    Write-Host "  3. In Google Play Console -> Users and permissions -> Invite new users, add the service"
    Write-Host "     account email and grant App permissions (Release to testing tracks / Manage releases)."
    Write-Host "  4. Save the JSON key to '$DefaultPath' (gitignored),"
    Write-Host "     OR set `$env:PLAY_SERVICE_ACCOUNT_JSON, OR pass -ServiceAccountJson <path>."
    Write-Host ""
}

# ==============================================================================
# Step 1: Parse pubspec.yaml & build identifiers
# ==============================================================================
Write-Step "1/7 Parsing version metadata from pubspec.yaml"
$PubspecPath = Join-Path $RepoRoot "pubspec.yaml"
if (-not (Test-Path $PubspecPath)) {
    throw "pubspec.yaml not found at '$PubspecPath'."
}

$VersionName = ""
$VersionCode = ""
foreach ($line in (Get-Content $PubspecPath -Encoding UTF8)) {
    if ($line -match "version:\s*([0-9\.]+)\+([0-9]+)") {
        $VersionName = $Matches[1]
        $VersionCode = $Matches[2]
        break
    }
}
if ([string]::IsNullOrWhiteSpace($VersionName) -or [string]::IsNullOrWhiteSpace($VersionCode)) {
    throw "Could not parse 'version: X.Y.Z+BUILD' from $PubspecPath."
}

$Tag = "v$VersionName"
$ReleaseTitle = "TGCrawl v$VersionName"
$ReleaseUrl = "https://github.com/$GitHubRepo/releases/tag/$Tag"
$BuildDir = Join-Path $RepoRoot "build"
$ApkPath = Join-Path $BuildDir "TGCrawl_v${VersionName}_GitHub.apk"
$AabPath = Join-Path $BuildDir "TGCrawl_v${VersionName}_PlayStore.aab"
$GhNotesFile = Join-Path $BuildDir "release_notes.md"
$PlayNotesFile = Join-Path $BuildDir "play_release_notes.txt"

Write-Host "Package: $PackageName | Repo: $GitHubRepo | Version: $VersionName | Build: $VersionCode | Tag: $Tag"

# ==============================================================================
# Step 2: Prepare GitHub release notes
# ==============================================================================
Write-Step "2/7 Preparing GitHub release notes"
$ChangelogPath = Join-Path $RepoRoot "changelog.md"
if (-not (Test-Path $ChangelogPath)) {
    $ChangelogPath = Join-Path $RepoRoot "CHANGELOG.md"
}
$SectionLines = @()
$UseGenerateNotes = $false

if (-not [string]::IsNullOrWhiteSpace($ReleaseNotes)) {
    $GhNotesContent = ($ReleaseNotes -replace "`r`n", "`n").TrimEnd() + "`n"
    Write-Host "Using supplied -ReleaseNotes ($($GhNotesContent.Length) chars)."
} else {
    $SectionLines = Extract-ChangelogSection -ChangelogPath $ChangelogPath -VersionName $VersionName
    if ($SectionLines.Count -gt 0) {
        $GhNotesContent = ($SectionLines -join "`n") + "`n"
        Write-Host "Extracted $($SectionLines.Count) lines from $($SectionLines[0])"
    } else {
        $UseGenerateNotes = $true
        $GhNotesContent = ""
        Write-Host "No changelog.md section found; GitHub release will use --generate-notes." -ForegroundColor Yellow
    }
}

if (-not $UseGenerateNotes) {
    if (-not (Test-Path $BuildDir)) {
        New-Item -ItemType Directory -Path $BuildDir -Force | Out-Null
    }
    [System.IO.File]::WriteAllText($GhNotesFile, $GhNotesContent, $Utf8NoBom)
    Write-Host "Wrote GitHub release notes: $GhNotesFile"
}

# ==============================================================================
# Step 3: Build & validate Play Store "What's new" notes (<= 500 chars)
# ==============================================================================
Write-Step "3/7 Formatting Play Store release notes (en-US, <= 500 chars)"
$PlayNotesFinal = Build-PlayStoreNotes `
    -CustomNotes $ReleaseNotes `
    -SectionLines $SectionLines `
    -VersionName $VersionName `
    -VersionCode $VersionCode `
    -ReleaseUrl $ReleaseUrl

Write-Host "Play Store notes length: $($PlayNotesFinal.Length)/500 chars"
Write-Host "--- Play Store What's New Preview ---"
Write-Host $PlayNotesFinal
Write-Host "-------------------------------------"

if (-not (Test-Path $BuildDir)) {
    New-Item -ItemType Directory -Path $BuildDir -Force | Out-Null
}
[System.IO.File]::WriteAllText($PlayNotesFile, $PlayNotesFinal, $Utf8NoBom)

# ==============================================================================
# Step 4: Build or stage APK & AAB artifacts
# ==============================================================================
Write-Step "4/7 Building / staging release artifacts"
$BuildScript = Join-Path $RepoRoot "build_releases.ps1"
$FlutterApk = Join-Path $BuildDir "app\outputs\flutter-apk\app-release.apk"
$FlutterAab = Join-Path $BuildDir "app\outputs\bundle\release\app-release.aab"

if ($SkipBuild) {
    Write-Host "Skipping build (-SkipBuild specified)."
} else {
    Push-Location $RepoRoot
    try {
        if (Test-Path $BuildScript) {
            & $BuildScript
            if ($LASTEXITCODE -ne 0) {
                throw "build_releases.ps1 failed with exit code $LASTEXITCODE."
            }
        } else {
            & flutter build apk --release
            if ($LASTEXITCODE -ne 0) { throw "flutter build apk --release failed." }
            & flutter build appbundle --release
            if ($LASTEXITCODE -ne 0) { throw "flutter build appbundle --release failed." }
        }
    } finally {
        Pop-Location
    }
}

if (-not (Test-Path $ApkPath) -and (Test-Path $FlutterApk)) {
    Copy-Item -Path $FlutterApk -Destination $ApkPath -Force
    Write-Host "Staged GitHub APK: $ApkPath"
}
if (-not (Test-Path $AabPath) -and (Test-Path $FlutterAab)) {
    Copy-Item -Path $FlutterAab -Destination $AabPath -Force
    Write-Host "Staged Play Store AAB: $AabPath"
}

# ==============================================================================
# Step 5: Git default branch & tag workflow
# ==============================================================================
Write-Step "5/7 Git '$DefaultBranch' branch & tag workflow"
if ($SkipGit) {
    Write-Host "Skipping Git workflow (-SkipGit specified)."
} else {
    $GitExe = Resolve-Executable -Name "git" -FallbackPaths @(
        "C:\Program Files\Git\bin\git.exe",
        "C:\Program Files\Git\cmd\git.exe",
        "$env:ProgramFiles\Git\bin\git.exe",
        "$env:ProgramFiles\Git\cmd\git.exe",
        "$env:LOCALAPPDATA\Programs\Git\cmd\git.exe"
    )
    if (-not $GitExe) {
        throw "'git' was not found on PATH or standard install locations."
    }

    $currentBranch = (& $GitExe -C $RepoRoot branch --show-current).Trim()
    if ($LASTEXITCODE -ne 0) {
        throw "Failed to determine current git branch."
    }

    if ($currentBranch -ne $DefaultBranch) {
        & $GitExe -C $RepoRoot show-ref --verify --quiet "refs/heads/$DefaultBranch"
        $hasLocalMain = ($LASTEXITCODE -eq 0)
        & $GitExe -C $RepoRoot show-ref --verify --quiet "refs/remotes/origin/$DefaultBranch"
        $hasRemoteMain = ($LASTEXITCODE -eq 0)

        if (-not $hasLocalMain -and -not $hasRemoteMain) {
            throw "Current branch is '$currentBranch', and neither local '$DefaultBranch' nor 'origin/$DefaultBranch' exists. Create '$DefaultBranch' first or pass -SkipGit."
        }

        if ($hasLocalMain) {
            $checkoutOut = & $GitExe -C $RepoRoot checkout $DefaultBranch 2>&1
        } else {
            $checkoutOut = & $GitExe -C $RepoRoot checkout -b $DefaultBranch "origin/$DefaultBranch" 2>&1
        }
        if ($LASTEXITCODE -ne 0) {
            Write-Host ($checkoutOut -join "`n") -ForegroundColor Red
            throw "Failed to safely switch from '$currentBranch' to '$DefaultBranch' (likely due to uncommitted changes on '$currentBranch'). Commit or stash them first; no files were clobbered."
        }
    } else {
        Write-Host "Already on '$DefaultBranch' branch."
    }

    $dirtyAfter = @(& $GitExe -C $RepoRoot status --short)
    $isDirtyAfter = ($dirtyAfter.Count -gt 0 -and -not [string]::IsNullOrWhiteSpace(($dirtyAfter -join "")))
    if ($isDirtyAfter) {
        Write-Host "Uncommitted changes detected on '$DefaultBranch':"
        $dirtyAfter | ForEach-Object { Write-Host "  $_" }
        $commitMsg = "chore(release): $Tag ($VersionCode)"
        $answer = Read-Host "Stage all changes and commit as '$commitMsg'? [y/N]"
        if ($answer -notin @("y", "Y", "yes", "YES")) {
            throw "Aborted by user due to uncommitted changes on '$DefaultBranch'."
        }

        & $GitExe -C $RepoRoot add -A
        if ($LASTEXITCODE -ne 0) { throw "git add -A failed." }

        $stagedFiles = @(& $GitExe -C $RepoRoot diff --cached --name-only)
        foreach ($sf in $stagedFiles) {
            if ($sf -match "service-account.*\.json$" -or
                $sf -match "(^|[\\/])gen-lang-client-.*\.json$" -or
                $sf -match "(^|[\\/])key\.properties$" -or
                $sf -match "\.(jks|keystore)$") {
                & $GitExe -C $RepoRoot reset HEAD -- $sf | Out-Null
                throw "Refusing to commit potential credential file '$sf'. Ensure it is gitignored."
            }
        }

        & $GitExe -C $RepoRoot commit -m $commitMsg
        if ($LASTEXITCODE -ne 0) { throw "git commit failed." }
    } else {
        Write-Host "Working tree is clean."
    }

    & $GitExe -C $RepoRoot rev-parse -q --verify "refs/tags/$Tag" | Out-Null
    if ($LASTEXITCODE -ne 0) {
        & $GitExe -C $RepoRoot tag -a $Tag -m "$ReleaseTitle ($VersionCode)"
        if ($LASTEXITCODE -ne 0) { throw "git tag '$Tag' failed." }
    } else {
        Write-Host "Tag '$Tag' already exists locally."
    }

    $env:GIT_TERMINAL_PROMPT = "0"
    $env:GCM_INTERACTIVE = "never"
    $step5GhExe = Resolve-Executable -Name "gh" -FallbackPaths @(
        "C:\Program Files\GitHub CLI\gh.exe",
        "$env:ProgramFiles\GitHub CLI\gh.exe",
        "$env:LOCALAPPDATA\Programs\GitHub CLI\gh.exe"
    )
    if ($step5GhExe) {
        $prevPref = $ErrorActionPreference
        try {
            $ErrorActionPreference = "Continue"
            $null = & $step5GhExe auth status 2>&1
            if ($LASTEXITCODE -eq 0) {
                $null = & $step5GhExe auth setup-git 2>&1
            }
        } finally {
            $ErrorActionPreference = $prevPref
        }
    }

    & $GitExe -C $RepoRoot push origin $DefaultBranch
    if ($LASTEXITCODE -ne 0) { throw "git push origin $DefaultBranch failed." }
    & $GitExe -C $RepoRoot push origin $Tag
    if ($LASTEXITCODE -ne 0) { throw "git push origin $Tag failed." }
}

# ==============================================================================
# Step 6: GitHub Release via gh CLI
# ==============================================================================
Write-Step "6/7 Publishing GitHub Release"
if ($SkipGitHub) {
    Write-Host "Skipping GitHub release (-SkipGitHub specified)."
} else {
    $GhExe = Resolve-Executable -Name "gh" -FallbackPaths @(
        "C:\Program Files\GitHub CLI\gh.exe",
        "$env:ProgramFiles\GitHub CLI\gh.exe",
        "$env:LOCALAPPDATA\Programs\GitHub CLI\gh.exe"
    )
    $ghReady = $true
    if (-not $GhExe) {
        $ghReady = $false
        Write-Host "GitHub CLI ('gh') not found. Install and authenticate with:" -ForegroundColor Yellow
        Write-Host "  winget install GitHub.cli"
        Write-Host "  gh auth login"
    } else {
        $prevPref = $ErrorActionPreference
        $ErrorActionPreference = "Continue"
        $null = & $GhExe auth status 2>&1
        $authCode = $LASTEXITCODE
        $ErrorActionPreference = $prevPref
        if ($authCode -ne 0) {
            $ghReady = $false
            Write-Host "GitHub CLI ('gh') is not authenticated. Run:" -ForegroundColor Yellow
            Write-Host "  gh auth login"
        }
    }

    if (-not $ghReady) {
        throw "GitHub CLI is missing or unauthenticated. See setup instructions above."
    }
    if (-not (Test-Path $ApkPath)) {
        throw "GitHub APK artifact not found at '$ApkPath'."
    }

    $ghArgs = @(
        "release", "create", $Tag, $ApkPath,
        "--repo", $GitHubRepo,
        "--title", $ReleaseTitle,
        "--target", $DefaultBranch
    )
    if ($PreRelease) {
        $ghArgs += "--prerelease"
    }
    if ($UseGenerateNotes) {
        $ghArgs += "--generate-notes"
    } else {
        $ghArgs += @("--notes-file", $GhNotesFile)
    }

    & $GhExe @ghArgs
    if ($LASTEXITCODE -ne 0) {
        throw "gh release create failed with exit code $LASTEXITCODE."
    }
}

# ==============================================================================
# Step 7: Google Play Store upload (androidpublisher/v3)
# ==============================================================================
Write-Step "7/7 Publishing AAB to Google Play Store (track: '$Track')"
if ($SkipPlayStore) {
    Write-Host "Skipping Play Store upload (-SkipPlayStore specified)."
} else {
    $DefaultSaPath = Join-Path $RepoRoot "android\play-service-account.json"
    $ResolvedSaPath = Resolve-ServiceAccountPath -ExplicitPath $ServiceAccountJson -RootDir $RepoRoot

    if ([string]::IsNullOrWhiteSpace($ResolvedSaPath) -or -not (Test-Path $ResolvedSaPath)) {
        Write-Host "Play Store Service Account JSON not found at: $ResolvedSaPath" -ForegroundColor Yellow
        Show-PlayConsoleSetupInstructions -DefaultPath $DefaultSaPath
        exit 1
    }
    if (-not (Test-Path $AabPath)) {
        throw "Play Store AAB artifact not found at '$AabPath'."
    }

    Write-Host "Using service account JSON: $ResolvedSaPath"
    Write-Host "Obtaining Google Play OAuth2 access token..."
    $accessToken = Get-GooglePlayAccessToken -JsonPath $ResolvedSaPath
    $authHeaders = @{ Authorization = "Bearer $accessToken" }
    $baseApiUrl = "https://androidpublisher.googleapis.com/androidpublisher/v3/applications/$PackageName/edits"
    $uploadApiUrl = "https://androidpublisher.googleapis.com/upload/androidpublisher/v3/applications/$PackageName/edits"

    $editId = $null
    try {
        Write-Host "Creating Play Developer API edit..."
        $editResp = Invoke-RestMethod -Method Post -Uri $baseApiUrl `
            -Headers $authHeaders `
            -ContentType "application/json" `
            -Body "{}"
        $editId = [string]$editResp.id
        if ([string]::IsNullOrWhiteSpace($editId)) {
            throw "Play API edits.insert returned empty edit id."
        }

        Write-Host "Uploading AAB bundle ($AabPath)..."
        $bundleResp = Invoke-RestMethod -Method Post `
            -Uri "$uploadApiUrl/$editId/bundles?uploadType=media" `
            -Headers $authHeaders `
            -ContentType "application/octet-stream" `
            -InFile $AabPath `
            -TimeoutSec 600
        $uploadedVersionCode = [string]$bundleResp.versionCode
        if ([string]::IsNullOrWhiteSpace($uploadedVersionCode)) {
            $uploadedVersionCode = $VersionCode
        }
        Write-Host "Uploaded bundle versionCode: $uploadedVersionCode"

        Write-Host "Updating track '$Track' with en-US release notes..."
        $trackPayload = @{
            track    = $Track
            releases = @(
                @{
                    name         = "$VersionName ($VersionCode)"
                    versionCodes = @($uploadedVersionCode)
                    status       = "completed"
                    releaseNotes = @(
                        @{
                            language = "en-US"
                            text     = $PlayNotesFinal
                        }
                    )
                }
            )
        } | ConvertTo-Json -Depth 6 -Compress
        $trackBytes = $Utf8NoBom.GetBytes($trackPayload)

        $null = Invoke-RestMethod -Method Put `
            -Uri "$baseApiUrl/$editId/tracks/$Track" `
            -Headers $authHeaders `
            -ContentType "application/json; charset=utf-8" `
            -Body $trackBytes

        $commitUri = "${baseApiUrl}/${editId}:commit"
        $usedChangesNotSentForReview = $false
        Write-Host "Committing Play Store edit ($editId)..."
        try {
            $commitResp = Invoke-RestMethod -Method Post `
                -Uri $commitUri `
                -Headers $authHeaders `
                -ContentType "application/json" `
                -Body "{}"
        } catch {
            $commitErrorDetail = Get-HttpErrorDetail -ExceptionRecord $_
            if ($commitErrorDetail -match "changesNotSentForReview") {
                Write-Host "WARNING: Play Console refused auto-submission to review ($commitErrorDetail). Retrying commit with changesNotSentForReview=true..." -ForegroundColor Yellow
                $usedChangesNotSentForReview = $true
                $commitResp = Invoke-RestMethod -Method Post `
                    -Uri "${baseApiUrl}/${editId}:commit?changesNotSentForReview=true" `
                    -Headers $authHeaders `
                    -ContentType "application/json" `
                    -Body "{}"
            } else {
                throw $commitErrorDetail
            }
        }

        if ($usedChangesNotSentForReview) {
            Write-Host "Play Store edit committed with changesNotSentForReview=true! Edit ID: $($commitResp.id)" -ForegroundColor Green
            Write-Host "Edit is committed and ready in Google Play Console (check Publishing Overview / Track '$Track' if Play Console requires a manual 'Send for review' click)." -ForegroundColor Yellow
        } else {
            Write-Host "Play Store release committed! Edit ID: $($commitResp.id)" -ForegroundColor Green
        }
    } catch {
        $detail = Get-HttpErrorDetail -ExceptionRecord $_
        if ($editId) {
            try {
                Invoke-RestMethod -Method Delete -Uri "$baseApiUrl/$editId" -Headers $authHeaders | Out-Null
            } catch {}
        }
        throw "Google Play Store upload failed: $detail"
    }
}

Write-Host ""
Write-Host "Release publish pipeline finished successfully." -ForegroundColor Green
exit 0
