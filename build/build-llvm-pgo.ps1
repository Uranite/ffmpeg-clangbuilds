[CmdletBinding()]
param(
    [string]$Version = '',
    [string]$Root = '',
    [string]$WorkDir = '',
    [int]$Jobs = 0,
    [string]$Targets = 'Native',
    [string]$Projects = 'clang;lld',
    [switch]$KeepStages,
    [switch]$SkipPackage,
    [switch]$SysDeps
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false

$repoRoot = (Split-Path $PSScriptRoot).Replace('\', '/')
if (!$Root) { $Root = $repoRoot }
$Root = $Root.Replace('\', '/').TrimEnd('/')
if ($Root -match '\s') { throw "Root path must not contain spaces: $Root" }
if (!$WorkDir) { $WorkDir = "${Root}/llvm-pgo-work" }
$WorkDir = $WorkDir.Replace('\', '/').TrimEnd('/')
if (!$Jobs -or $Jobs -lt 1) { $Jobs = [int]$env:NUMBER_OF_PROCESSORS }

function log($msg) { Write-Host "[$(Get-Date -Format 'HH:mm:ss')] $msg" -ForegroundColor Cyan }

if (!$Version) {
    $tag = (curl.exe -fsSL https://api.github.com/repos/llvm/llvm-project/releases/latest | ConvertFrom-Json).tag_name
    if (!$tag -or $tag -notmatch '^llvmorg-') { throw "could not resolve latest llvmorg release tag" }
    $Version = $tag -replace '^llvmorg-', ''
}
$ref = "llvmorg-$Version"
log "LLVM PGO build version $Version (targets: $Targets, projects: $Projects, jobs: $Jobs)"

# stage host tools (LLVM stage-0, MSVC CRT headers/libs, Windows SDK, CMake, Ninja, Python, NASM) and zlib/zstd
$oldEAP = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
& pwsh -NoProfile -ExecutionPolicy Bypass -File "${Root}/build/build.ps1" --toolchain-only --inner $Jobs --jobs 1
$ErrorActionPreference = $oldEAP
if ($LASTEXITCODE) { throw "toolchain staging failed ($LASTEXITCODE)" }

$OPT = "${Root}/opt"
$PREFIX = "${Root}/prefix"
$LLVM0 = "${OPT}/llvm"
foreach ($req in @("$LLVM0/bin/clang.exe", "$LLVM0/bin/clang++.exe", "$LLVM0/bin/lld-link.exe", "$LLVM0/bin/llvm-lib.exe", "$LLVM0/bin/llvm-ar.exe", "$LLVM0/bin/llvm-profdata.exe", "${OPT}/cmake/bin/cmake.exe", "${OPT}/ninja/ninja.exe", "${PREFIX}/lib/z.lib", "${PREFIX}/lib/zstd.lib")) {
    if (!(Test-Path $req)) { throw "required staging file missing: $req" }
}

$clangVerMajor = (& "$LLVM0/bin/clang.exe" --version | Select-Object -First 1)
if ($clangVerMajor -match 'version (\d+)\.') { $resMajor = $Matches[1] } else { $resMajor = $Version.Split('.')[0] }
$rtLibDir = (Get-ChildItem "${LLVM0}/lib/clang" -Directory | Sort-Object Name -Descending | Select-Object -First 1).FullName.Replace('\', '/') + "/lib/windows"

$srcDir = "${WorkDir}/src"
if (!(Test-Path "${srcDir}/llvm/CMakeLists.txt")) {
    log "Downloading LLVM source $ref"
    New-Item -ItemType Directory -Force $WorkDir | Out-Null
    $tarGz = "${WorkDir}/llvm-src.tar.gz"
    & curl.exe -fL --retry 4 --connect-timeout 30 -sS "https://codeload.github.com/llvm/llvm-project/tar.gz/refs/tags/$ref" -o $tarGz
    if ($LASTEXITCODE) { throw "failed to download LLVM source $ref" }
    if (Test-Path $srcDir) { Remove-Item -Recurse -Force $srcDir }
    New-Item -ItemType Directory -Force $srcDir | Out-Null
    & "$env:SystemRoot/System32/tar.exe" -xf $tarGz -C $srcDir --strip-components 1
    if ($LASTEXITCODE) { throw "failed to extract LLVM source" }
    Remove-Item -Force $tarGz -ErrorAction Ignore
}

$env:INCLUDE = @("${OPT}/msvc/include", "${OPT}/winsdk/include/ucrt", "${OPT}/winsdk/include/um", "${OPT}/winsdk/include/shared", "${PREFIX}/include") -join ';'
$env:LIB = @("${OPT}/msvc/lib/x64", "${OPT}/winsdk/lib/ucrt/x64", "${OPT}/winsdk/lib/um/x64") -join ';'
$env:PATH = "${LLVM0}/bin;${OPT}/cmake/bin;${OPT}/ninja;${OPT}/python;${OPT}/nasm;${PREFIX}/bin;" + $env:PATH

$cmakeExe = "${OPT}/cmake/bin/cmake.exe"
$profdataExe = "${LLVM0}/bin/llvm-profdata.exe"
$llvmSrc = "${srcDir}/llvm"

# HandleLLVMOptions.cmake emits clang-cl style /clang: flags for compiler-rt lookup when building for MSVC ABI;
# rewrite to GNU-driver compatible -print-libgcc-file-name --rtlib=compiler-rt (accepted by both clang drivers)
$hoPath = "${llvmSrc}/cmake/modules/HandleLLVMOptions.cmake"
$hoText = [IO.File]::ReadAllText($hoPath)
if ($hoText.Contains('/clang:-print-libgcc-file-name /clang:--rtlib=compiler-rt')) {
    [IO.File]::WriteAllText($hoPath, $hoText.Replace('/clang:-print-libgcc-file-name /clang:--rtlib=compiler-rt', '-print-libgcc-file-name --rtlib=compiler-rt'), [Text.UTF8Encoding]::new($false))
}

function Invoke-CMakeBuild($name, $dir, $extraArgs, $buildTargets, $install) {
    if (Test-Path $dir) { Remove-Item -Recurse -Force $dir }
    New-Item -ItemType Directory -Force $dir | Out-Null
    log "[$name] configuring in $dir"
    $base = @(
        '-G', 'Ninja',
        '-S', $llvmSrc, '-B', $dir,
        '-DCMAKE_BUILD_TYPE=Release',
        "-DCMAKE_LINKER=$LLVM0/bin/lld-link.exe",
        "-DCMAKE_AR=$LLVM0/bin/llvm-ar.exe",
        "-DCMAKE_RANLIB=$LLVM0/bin/llvm-ranlib.exe",
        "-DCMAKE_RC_COMPILER=$LLVM0/bin/llvm-rc.exe",
        "-DCMAKE_MT=$LLVM0/bin/llvm-mt.exe",
        '-DCMAKE_MSVC_RUNTIME_LIBRARY=MultiThreaded',
        '-DCMAKE_CXX_SCAN_FOR_MODULES=OFF',
        '-DCMAKE_DISABLE_PRECOMPILE_HEADERS=ON',
        "-DLLVM_ENABLE_PROJECTS=$Projects",
        "-DLLVM_TARGETS_TO_BUILD=$Targets",
        '-DLLVM_ENABLE_ASSERTIONS=OFF',
        '-DLLVM_INCLUDE_TESTS=OFF',
        '-DLLVM_INCLUDE_EXAMPLES=OFF',
        '-DLLVM_INCLUDE_BENCHMARKS=OFF',
        '-DLLVM_INCLUDE_DOCS=OFF',
        '-DLLVM_ENABLE_LIBXML2=OFF',
        '-DLLVM_ENABLE_ZLIB=FORCE_ON',
        "-DZLIB_INCLUDE_DIR=${PREFIX}/include",
        "-DZLIB_LIBRARY_RELEASE=${PREFIX}/lib/z.lib",
        "-DZLIB_LIBRARY_DEBUG=${PREFIX}/lib/z.lib",
        '-DLLVM_ENABLE_ZSTD=FORCE_ON',
        "-Dzstd_INCLUDE_DIR=${PREFIX}/include",
        "-Dzstd_LIBRARY=${PREFIX}/lib/zstd.lib",
        '-DLLVM_ENABLE_RPMALLOC=OFF',
        '-DLLVM_INSTALL_TOOLCHAIN_ONLY=ON',
        '-DCOMPILER_RT_BUILD_BUILTINS=OFF',
        '-DCOMPILER_RT_BUILD_PROFILE=OFF',
        "-DCMAKE_INSTALL_PREFIX=${WorkDir}/out-$name"
    )
    $allArgs = $base + $extraArgs
    $logFile = "${WorkDir}/configure-$name.log"
    & $cmakeExe @allArgs > $logFile 2>&1
    if ($LASTEXITCODE) { Get-Content $logFile -Tail 40 | ForEach-Object { Write-Host $_ }; throw "[$name] cmake configure failed" }

    if ($buildTargets -and $buildTargets.Count) {
        log "[$name] building targets: $($buildTargets -join ' ')"
        $btLog = "${WorkDir}/build-$name.log"
        & $cmakeExe --build $dir --parallel $Jobs --target @buildTargets > $btLog 2>&1
        if ($LASTEXITCODE) { Get-Content $btLog -Tail 40 | ForEach-Object { Write-Host $_ }; throw "[$name] build failed (see $btLog)" }
    }
}

function Copy-ToolchainExtras($buildDir, $toDir) {
    # stage clang + LLVM binaries built in $buildDir/bin plus builtin headers and compiler-rt runtime libs
    New-Item -ItemType Directory -Force "${toDir}/bin" | Out-Null
    foreach ($exe in Get-ChildItem "${buildDir}/bin" -Filter '*.exe' -File -ErrorAction Ignore) {
        Copy-Item -Force $exe.FullName "${toDir}/bin"
    }
    foreach ($dll in Get-ChildItem "${buildDir}/bin" -Filter '*.dll' -File -ErrorAction Ignore) {
        Copy-Item -Force $dll.FullName "${toDir}/bin"
    }
    if (Test-Path "${buildDir}/lib/clang") {
        New-Item -ItemType Directory -Force "${toDir}/lib" | Out-Null
        Copy-Item -Recurse -Force "${buildDir}/lib/clang" "${toDir}/lib/"
    }
    $sRtDir = (Get-ChildItem "${toDir}/lib/clang" -Directory -ErrorAction Ignore | Sort-Object Name -Descending | Select-Object -First 1).FullName
    if ($sRtDir) {
        New-Item -ItemType Directory -Force "${sRtDir}/lib/windows" | Out-Null
        foreach ($rt in 'clang_rt.builtins-x86_64.lib', 'clang_rt.profile-x86_64.lib') {
            $rtFile = Join-Path $rtLibDir $rt
            if (Test-Path $rtFile -and !(Test-Path "${sRtDir}/lib/windows/$rt")) {
                Copy-Item -Force $rtFile "${sRtDir}/lib/windows"
            }
        }
    }
}

# Stage 1: bootstrap release compiler with MSVC CRT /MT
$s1Dir = "${WorkDir}/stage1"
$stage1Flags = @(
    "-DCMAKE_C_COMPILER=$LLVM0/bin/clang.exe",
    "-DCMAKE_CXX_COMPILER=$LLVM0/bin/clang++.exe",
    '-DCMAKE_C_COMPILER_TARGET=x86_64-pc-windows-msvc',
    '-DCMAKE_CXX_COMPILER_TARGET=x86_64-pc-windows-msvc',
    '-DCMAKE_C_FLAGS=-O3 -fms-runtime-lib=static -D_CRT_SECURE_NO_WARNINGS',
    '-DCMAKE_CXX_FLAGS=-O3 -fms-runtime-lib=static -D_CRT_SECURE_NO_WARNINGS',
    "-DCMAKE_EXE_LINKER_FLAGS=-L${PREFIX}/lib -fuse-ld=lld -fms-runtime-lib=static",
    "-DCMAKE_SHARED_LINKER_FLAGS=-fuse-ld=lld -fms-runtime-lib=static"
)
Invoke-CMakeBuild 'stage1' $s1Dir $stage1Flags @('clang', 'lld', 'llvm-ar', 'llvm-lib', 'llvm-config', 'llvm-tblgen', 'clang-tblgen', 'llvm-rc', 'llvm-mt', 'llvm-profdata') $false

$s1Inst = "${WorkDir}/out-stage1"
Copy-ToolchainExtras $s1Dir "${s1Inst}"
$s1Bin = "${s1Dir}/bin"

# Stage 2: IR-instrumented compiler built by stage-1 clang
$s2Dir = "${WorkDir}/stage2-instrumented"
$profDir = "${s2Dir}/profiles"
$commonProf = @(
    "-DCMAKE_C_COMPILER=${s1Bin}/clang.exe",
    "-DCMAKE_CXX_COMPILER=${s1Bin}/clang++.exe",
    "-DCMAKE_C_COMPILER_TARGET=x86_64-pc-windows-msvc",
    "-DCMAKE_CXX_COMPILER_TARGET=x86_64-pc-windows-msvc",
    "-DLLVM_NATIVE_TOOL_DIR=${s1Bin}"
)
$stage2Flags = $commonProf + @(
    '-DLLVM_BUILD_INSTRUMENTED=IR',
    "-DLLVM_PROFILE_DATA_DIR=$profDir",
    '-DCMAKE_C_FLAGS=-O2 -fms-runtime-lib=static -D_CRT_SECURE_NO_WARNINGS -Wno-everything',
    '-DCMAKE_CXX_FLAGS=-O2 -fms-runtime-lib=static -D_CRT_SECURE_NO_WARNINGS -Wno-everything',
    "-DCMAKE_EXE_LINKER_FLAGS=-L${PREFIX}/lib -fuse-ld=lld -fms-runtime-lib=static",
    "-DCMAKE_SHARED_LINKER_FLAGS=-fuse-ld=lld -fms-runtime-lib=static"
)
Invoke-CMakeBuild 'stage2' $s2Dir $stage2Flags @('clang', 'lld', 'opt', 'llvm-readobj', 'llvm-lib') $false

# Training workload: compile real project dependencies with the instrumented compiler in an isolated training root.
# Also build a slice of LLVM C++ passes so compiler-internal C++ optimizer/back-end paths are well represented.
$s2Clang = "${s2Dir}/bin/clang.exe"
$s2Clangxx = "${s2Dir}/bin/clang++.exe"
if (!(Test-Path $s2Clangxx)) { $s2Clangxx = $s2Clang }

# link stage-0 runtime libraries into the instrumented toolchain dir so it runs self-contained
$s2Inst = "${WorkDir}/out-stage2"
Copy-ToolchainExtras $s2Dir "${s2Inst}"
$s2Clang = "${s2Inst}/bin/clang.exe"
$s2Clangxx = "${s2Inst}/bin/clang++.exe"
$s2Lld = "${s2Inst}/bin/lld-link.exe"

$profData = "${WorkDir}/llvm.profdata"
if (Test-Path "${WorkDir}/.skip-training-flag") {
    Remove-Item -Force "${WorkDir}/.skip-training-flag"
}

if (Test-Path $profDir) { Remove-Item -Recurse -Force $profDir }
New-Item -ItemType Directory -Force $profDir | Out-Null

$trainRoot = "${WorkDir}/training-root"
if (Test-Path "${trainRoot}/state") { Remove-Item -Recurse -Force "${trainRoot}/state" }

# Pre-seed tool staging from host opt to avoid re-downloading compilers/tools inside training root
New-Item -ItemType Directory -Force "${trainRoot}/opt" | Out-Null
foreach ($item in Get-ChildItem "${OPT}" -Directory -ErrorAction Ignore | Where-Object { $_.Name -ne 'llvm' }) {
    $dst = "${trainRoot}/opt/$($item.Name)"
    if (!(Test-Path $dst)) {
        cmd /c mklink /J "$($dst.Replace('/', '\'))" "$($item.FullName)" | Out-Null
    }
}
# copy shim and msys from host (or let build.ps1 stage msys via junction to opt)
foreach ($d in 'msys', 'shim') {
    if (Test-Path "${Root}/${d}" -and !(Test-Path "${trainRoot}/${d}")) {
        cmd /c mklink /J "${trainRoot}\${d}" "$("${Root}/${d}".Replace('/', '\'))" | Out-Null
    }
}
if (Test-Path "${Root}/cache") {
    if (!(Test-Path "${trainRoot}/cache")) { cmd /c mklink /J "${trainRoot}\cache" "$("${Root}/cache".Replace('/', '\'))" | Out-Null }
}

# point build.ps1's LLVM dir to instrumented compiler by giving a real directory (MSYS cannot invoke symlinks easily)
$trainLlvm = "${WorkDir}/train-llvm"
if (Test-Path $trainLlvm) { Remove-Item -Recurse -Force $trainLlvm }
Copy-Item -Recurse -Force "${s2Inst}" $trainLlvm

# run a set of representative native C/C++/ASM dependency builds using the instrumented compiler
$trainDeps = @('zlib', 'brotli', 'ogg', 'opus', 'dav1d', 'vorbis', 'mp3lame', 'theora', 'fribidi', 'unibreak', 'libpng')
$env:PATH = "${LLVM0}/bin;${OPT}/cmake/bin;${OPT}/ninja;${OPT}/python;${OPT}/nasm;" + $env:PATH
$env:LLVM_PROFILE_FILE = "${profDir}/train_%p_%m.profraw"
log "Training PGO on native project dependency builds: $($trainDeps -join ', ')"
& pwsh -NoProfile -ExecutionPolicy Bypass -File "${Root}/build/build.ps1" --root $trainRoot --llvm $trainLlvm --only ($trainDeps -join ',') --deps-only --jobs 2 --inner $([Math]::Max(2, [int]($Jobs / 2)))
if ($LASTEXITCODE) { throw "instrumented training dependency build failed ($LASTEXITCODE)" }
Remove-Item Env:LLVM_PROFILE_FILE -ErrorAction Ignore

$rawFiles = @(Get-ChildItem -Path $profDir -Filter '*.profraw' -File -ErrorAction Ignore | ForEach-Object FullName)
log "Collected $($rawFiles.Count) .profraw profile files"
if ($rawFiles.Count -lt 10) { throw "too few profraw files generated ($($rawFiles.Count))" }
& $profdataExe merge -output="$profData" @rawFiles
if ($LASTEXITCODE) { throw "llvm-profdata merge failed ($LASTEXITCODE)" }
log "Merged profile size: $((Get-Item $profData).Length) bytes"

# Stage 3: final PGO-optimized compiler
$s3Dir = "${WorkDir}/stage3-pgo"
$stage3Flags = $commonProf + @(
    "-DLLVM_PROFDATA_FILE=$profData",
    '-DCMAKE_C_FLAGS=-O3 -fms-runtime-lib=static -D_CRT_SECURE_NO_WARNINGS -Wno-everything -Wno-backend-plugin',
    '-DCMAKE_CXX_FLAGS=-O3 -fms-runtime-lib=static -D_CRT_SECURE_NO_WARNINGS -Wno-everything -Wno-backend-plugin',
    "-DCMAKE_EXE_LINKER_FLAGS=-L${PREFIX}/lib -fuse-ld=lld -fms-runtime-lib=static",
    "-DCMAKE_SHARED_LINKER_FLAGS=-fuse-ld=lld -fms-runtime-lib=static"
)
$finalTools = @('clang', 'lld', 'llvm-ar', 'llvm-lib', 'llvm-nm', 'llvm-ranlib', 'llvm-strip', 'llvm-rc', 'llvm-mt', 'llvm-profdata', 'llvm-strings', 'llvm-objcopy', 'llvm-objdump', 'llvm-dlltool', 'llvm-readobj', 'llvm-link', 'opt', 'llvm-config', 'llvm-tblgen', 'clang-tblgen')
Invoke-CMakeBuild 'stage3' $s3Dir $stage3Flags $finalTools $false

$s3Inst = "${WorkDir}/out-stage3"
Copy-ToolchainExtras $s3Dir "${s3Inst}"

# Validate final PGO compiler
$verOut = & "${s3Inst}/bin/clang.exe" --version 2>&1
log "Final compiler: $verOut"
$trainHello = "${WorkDir}/pgo-smoke.cpp"
[IO.File]::WriteAllText($trainHello, "#include <cstdio>`n#include <vector>`n#include <algorithm>`nint main(){ std::vector<int> v{5,3,1,4}; std::sort(v.begin(), v.end()); std::printf(`"%d\n`", v[0]); return v[0]-1; }`n", [Text.UTF8Encoding]::new($false))
& "${s3Inst}/bin/clang++.exe" -O2 -fms-runtime-lib=static $trainHello -o "${WorkDir}/pgo-smoke.exe"
if ($LASTEXITCODE) { throw "PGO compiler failed to compile smoke program" }
& "${WorkDir}/pgo-smoke.exe"
if ($LASTEXITCODE) { throw "PGO-compiled smoke binary failed at runtime" }

# Self-contained archive in the layout build.ps1 --llvm expects (<dir>/bin/clang.exe)
$pkgName = "llvm-pgo-$Version-win64"
$pkgDir = "${WorkDir}/pkg/${pkgName}"
if (Test-Path "${WorkDir}/pkg") { Remove-Item -Recurse -Force "${WorkDir}/pkg" }
New-Item -ItemType Directory -Force $pkgDir | Out-Null
Copy-Item -Recurse -Force "${s3Inst}/*" $pkgDir/

$depsHash = ''
$hashSrc = @((Get-Content -Raw "${Root}/build/deps.psd1"), (Get-Content -Raw "${Root}/build/dag.ps1"), (Get-Content -Raw "${Root}/build/deps-core.ps1"), (Get-Content -Raw "${Root}/build/deps-codecs.ps1"), (Get-Content -Raw "${Root}/build/deps-media.ps1"), (Get-Content -Raw "${Root}/build/deps-hw-media.ps1")) -join "`n"
$depsHash = [BitConverter]::ToString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($hashSrc))).Replace('-', '').ToLowerInvariant()

$manifest = [ordered]@{
    llvmVersion = $Version
    tag = $ref
    depsHash = $depsHash
    sourceCommit = (git ls-remote https://github.com/llvm/llvm-project.git "refs/tags/$ref" | ForEach-Object { ($_ -split '\s+')[0] })
    buildType = 'IR PGO'
    projects = $Projects
    targets = $Targets
    crt = 'MSVC static (/MT)'
    profileFileBytes = (Get-Item $profData).Length
    dateUtc = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
}
$manifest | ConvertTo-Json -Depth 3 | Set-Content "${pkgDir}/pgo-manifest.json" -Encoding utf8
$manifest | ConvertTo-Json -Depth 3 | Set-Content "${s3Inst}/pgo-manifest.json" -Encoding utf8

if (!$SkipPackage) {
    $artDir = "${Root}/artifacts"
    New-Item -ItemType Directory -Force $artDir | Out-Null
    $manifest | ConvertTo-Json -Depth 3 | Set-Content "${artDir}/${pkgName}.manifest.json" -Encoding utf8
    if ($SysDeps) {
        $sevenZip = (Get-Command 7z -CommandType Application -ErrorAction Ignore).Source
        if (!$sevenZip -and (Test-Path 'C:\Program Files\7-Zip\7z.exe')) { $sevenZip = 'C:\Program Files\7-Zip\7z.exe' }
        if (!$sevenZip) { throw '-SysDeps requires 7-Zip installed on the system (7z.exe not found)' }
    } else {
        $sevenZip = "${OPT}/tools-bin/7zr.exe"
        if (!(Test-Path $sevenZip)) {
            New-Item -ItemType Directory -Force "${OPT}/tools-bin" | Out-Null
            & curl.exe -fsSL https://www.7-zip.org/a/7zr.exe -o $sevenZip
            if ($LASTEXITCODE) { throw "failed to download 7zr.exe" }
        }
    }
    Push-Location "${WorkDir}/pkg"
    try {
        & $sevenZip a -mx7 -m0=LZMA2 -mmt=on "${artDir}/${pkgName}.7z" $pkgName | Out-Host
        if ($LASTEXITCODE) { & $sevenZip a -mx7 -m0=LZMA2 "${artDir}/${pkgName}.7z" $pkgName | Out-Host }
        if ($LASTEXITCODE -or !(Test-Path "${artDir}/${pkgName}.7z")) { throw "7z archive creation failed" }
    } finally { Pop-Location }
    $sums = @(Get-FileHash "${artDir}/${pkgName}.7z" -Algorithm SHA256 | ForEach-Object { "$($_.Hash.ToLowerInvariant())  $(Split-Path -Leaf $_.Path)" })
    $sums | Set-Content "${artDir}/llvm-pgo-checksums.sha256" -Encoding ascii
    log "Packaged LLVM PGO toolchain into $artDir"
}

if (!$KeepStages) {
    foreach ($d in @($s1Dir, $s2Dir, $trainRoot, $s3Dir, $trainLlvm)) {
        Remove-Item -Recurse -Force -ErrorAction Ignore $d
    }
}

if ($env:GITHUB_OUTPUT) {
    "version=$Version" | Add-Content $env:GITHUB_OUTPUT
    "stage_dir=$pkgDir" | Add-Content $env:GITHUB_OUTPUT
}
log "Done."
