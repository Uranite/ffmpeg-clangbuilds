[CmdletBinding()]
param(
    [string]$Ref = 'main',
    [switch]$Validate,
    [Alias('Commit')]
    [switch]$CommitChanges,
    [switch]$Push,
    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false

$root = (Resolve-Path (Split-Path $PSScriptRoot)).Path
$pinsFile = Join-Path $root 'build/deps.psd1'
$pins = Get-Content -Raw $pinsFile
$m = [regex]::Match($pins, "(?ms)svtav1\s*=\s*@\{\s*Repo\s*=\s*'([^']+)'\s*;\s*Commit\s*=\s*'([^']+)'")
if (!$m.Success) { throw "Could not find svtav1 pin in build/deps.psd1" }
$repo = $m.Groups[1].Value
$current = $m.Groups[2].Value

if ($Ref -match '^[0-9a-f]{40}$') {
    $commitSha = $Ref
} else {
    $out = @(git ls-remote $repo $Ref "refs/heads/$Ref" "refs/tags/$Ref" 2>$null)
    if ($out.Count -eq 0) { throw "Cannot resolve ref '$Ref' in $repo" }
    $peeled = $out | Where-Object { $_.EndsWith('^{}') } | Select-Object -First 1
    $shaLine = $out[0]
    if ($peeled) { $shaLine = $peeled }
    $commitSha = ($shaLine -split '\s+')[0]
}

$version = if ($Ref -match '^v[0-9]') { $Ref } else { "${Ref}@$($commitSha.Substring(0, 12))" }
Write-Host "Repository: $repo`nRef:        $Ref`nCommit:     $commitSha`nCurrent:    $current"

$changed = $commitSha -ne $current
if ($changed -and !$DryRun) {
    $replacement = "    svtav1        = @{ Repo = '$repo'; Commit = '$commitSha' }"
    $updated = [regex]::Replace($pins, "(?m)^\s*svtav1\s*=\s*@\{\s*Repo\s*=\s*'[^']+'\s*;\s*Commit\s*=\s*'[^']+'\s*\}", $replacement)
    if ($updated -ceq $pins) { throw "Failed to update svtav1 pin in build/deps.psd1" }
    [IO.File]::WriteAllText($pinsFile, $updated, [Text.UTF8Encoding]::new($false))
    Write-Host "Updated build/deps.psd1"
}

if ($Validate -and $changed -and !$DryRun) {
    $tmp = Join-Path $env:TEMP "fl-svtav1-$commitSha"
    Remove-Item -Recurse -Force -ErrorAction Ignore $tmp
    git clone --depth 1 $repo $tmp
    git -C $tmp fetch --depth 1 origin $commitSha
    git -C $tmp checkout --detach $commitSha
    $bdir = Join-Path $tmp 'build-fl-validate'
    cmake -S $tmp -B $bdir -G Ninja -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF -DBUILD_TESTING=OFF -DBUILD_APPS=OFF -DSVT_AV1_LTO=OFF
    if ($LASTEXITCODE) { throw 'Validation configure failed' }
    cmake --build $bdir
    if ($LASTEXITCODE) { throw 'Validation build failed' }
    Remove-Item -Recurse -Force -ErrorAction Ignore $tmp
}

if ($env:GITHUB_OUTPUT) {
    @("changed=$($changed.ToString().ToLowerInvariant())", "commit=$commitSha", "version=$version", "repo=$repo") | Add-Content -Path $env:GITHUB_OUTPUT
}

if ($CommitChanges -and !$DryRun -and $changed) {
    git config user.name 'github-actions[bot]'
    git config user.email '41898282+github-actions[bot]@users.noreply.github.com'
    git add build/deps.psd1
    git commit -m "SVT-AV1-Tritium $version"
    if ($Push) { git push }
}
