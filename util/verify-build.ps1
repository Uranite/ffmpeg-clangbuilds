[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$Path
)

$ErrorActionPreference = 'Stop'

$binDir = (Resolve-Path $Path).Path
$ffmpeg = Join-Path $binDir 'ffmpeg.exe'
if (!(Test-Path $ffmpeg)) { throw "ffmpeg.exe not found in $binDir" }

$readobj = Get-Command llvm-readobj -CommandType Application -ErrorAction SilentlyContinue
if ($readobj) {
    $readobj = $readobj.Source
} elseif (Test-Path (Join-Path (Split-Path $PSScriptRoot) '.build/opt/llvm/bin/llvm-readobj.exe')) {
    $readobj = Join-Path (Split-Path $PSScriptRoot) '.build/opt/llvm/bin/llvm-readobj.exe'
} else {
    $readobj = $null
    Write-Warning 'llvm-readobj not found; skipping PE import audit'
}

$system32 = Join-Path $env:SystemRoot 'System32'
$forbiddenPattern = '^(vcruntime|msvcp|libgcc|libstdc\+\+|libwinpthread|libm|libmingw|mingw|msys-|cygwin|winpthread|pthreadgc)'

foreach ($pe in (Get-ChildItem $binDir -File | Where-Object Extension -in '.exe', '.dll')) {
    if (!$readobj) { break }
    $imports = & $readobj --coff-imports $pe.FullName | Select-String 'Name:' | ForEach-Object { ($_ -split 'Name:')[1].Trim().ToLowerInvariant() }
    $bad = $imports | Where-Object {
        $_ -match $forbiddenPattern -or (
            ($_ -notlike 'api-ms-win-*') -and ($_ -notlike 'ext-ms-*') -and !(Test-Path (Join-Path $system32 $_)) -and !(Test-Path (Join-Path $binDir $_))
        )
    }
    if ($bad) {
        Write-Host "FAIL: $($pe.Name) links unexpected DLLs: $($bad -join ', ')" -ForegroundColor Red
        exit 1
    }
    Write-Host "OK: $($pe.Name) imports: $($imports -join ', ')" -ForegroundColor Green
}

& $ffmpeg -hide_banner -version | Select-Object -First 4
& $ffmpeg -hide_banner -encoders 2>&1 | Select-String '264|265|av1|aac|opus|mp3|vp9' | ForEach-Object { $_.Line }

$tmp = Join-Path $env:TEMP "ffmpeg-clangbuilds-verify-$PID"
New-Item -ItemType Directory -Force $tmp | Out-Null
try {
    $encList = & $ffmpeg -hide_banner -encoders 2>&1 | Out-String
    $enc = if ($encList -match '\blibx264\b') { 'libx264' } else { 'mpeg4' }
    & $ffmpeg -y -v error -f lavfi -i 'testsrc2=size=640x360:rate=30:duration=2' -f lavfi -i 'sine=frequency=440:duration=2' -c:v $enc "${tmp}/test.mp4"
    if ($LASTEXITCODE) { throw 'encode test failed' }
    & $ffmpeg -v error -i "${tmp}/test.mp4" -f null -
    if ($LASTEXITCODE) { throw 'decode test failed' }
    Write-Host 'End-to-end encode/decode verification passed.' -ForegroundColor Green
} finally {
    Remove-Item -Recurse -Force -ErrorAction Ignore $tmp
}
