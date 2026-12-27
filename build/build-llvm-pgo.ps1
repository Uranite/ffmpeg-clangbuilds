[CmdletBinding()]
param(
    [string]$Version = '',
    [string]$Root = '',
    [string]$WorkDir = '',
    [int]$Jobs = 0,
    [string]$Targets = 'Native',
    [string]$Projects = 'clang;lld',
    [string]$TrainOnly = 'svtav1,dav1d,aom,x264,x265,libvpx,libass,libwebp,libjxl,sdl2,openssl,zlib,zstd',
    [switch]$FullBootstrap,
    [switch]$KeepStages,
    [switch]$SkipPackage
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false

$repoRoot = (Split-Path $PSScriptRoot).Replace('\', '/')
if (!$Root) { $Root = "${repoRoot}/.build" }
$Root = $Root.Replace('\', '/').TrimEnd('/')
if ($Root -match '\s') { throw "Root path must not contain spaces: $Root" }
if (!$WorkDir) { $WorkDir = "${Root}/llvm-pgo-work" }
$WorkDir = $WorkDir.Replace('\', '/').TrimEnd('/')
if (!$Jobs -or $Jobs -lt 1) { $Jobs = [int]$env:NUMBER_OF_PROCESSORS }

function log($msg) { Write-Host ("[{0}] >>>INFO<<< - {1}" -f (Get-Date -Format 'yyyy-MM-dd / HH:mm:ss'), $msg) -ForegroundColor Cyan }

if (!$Version) {
    $rels = curl.exe -fsSL 'https://api.github.com/repos/llvm/llvm-project/releases?per_page=30' | ConvertFrom-Json
    $tag = ($rels | Where-Object { !$_.draft -and $_.tag_name -like 'llvmorg-*' } | Select-Object -First 1).tag_name
    if (!$tag -or $tag -notmatch '^llvmorg-') { throw "could not resolve latest llvmorg release tag" }
    $Version = $tag -replace '^llvmorg-', ''
}
$ref = "llvmorg-$Version"
log "LLVM PGO build version $Version (targets: $Targets, projects: $Projects, jobs: $Jobs)"

# stage host tools (LLVM stage-0, MSVC CRT headers/libs, Windows SDK, CMake, Ninja, Python, NASM) and zlib/zstd
$oldEAP = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
& pwsh -NoProfile -ExecutionPolicy Bypass -File "${repoRoot}/build/build.ps1" --root $Root --toolchain-only --no-native --inner $Jobs --jobs 1
$ErrorActionPreference = $oldEAP
if ($LASTEXITCODE) { throw "toolchain staging failed ($LASTEXITCODE)" }

$OPT = "${Root}/opt"
$PREFIX = "${Root}/prefix"
$LLVM0 = "${OPT}/llvm"
foreach ($req in @("$LLVM0/bin/clang.exe", "$LLVM0/bin/clang++.exe", "$LLVM0/bin/lld-link.exe", "$LLVM0/bin/llvm-lib.exe", "$LLVM0/bin/llvm-ar.exe", "$LLVM0/bin/llvm-profdata.exe", "${OPT}/cmake/bin/cmake.exe", "${OPT}/ninja/ninja.exe", "${PREFIX}/lib/z.lib", "${PREFIX}/lib/zstd.lib")) {
    if (!(Test-Path $req)) { throw "required staging file missing: $req" }
}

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
$llvmSrc = "${srcDir}/llvm"

# HandleLLVMOptions.cmake emits clang-cl style /clang: flags for compiler-rt lookup when building for MSVC ABI;
# rewrite to GNU-driver compatible -print-libgcc-file-name --rtlib=compiler-rt (accepted by both clang drivers)
$hoPath = "${llvmSrc}/cmake/modules/HandleLLVMOptions.cmake"
$hoText = [IO.File]::ReadAllText($hoPath)
if ($hoText.Contains('/clang:-print-libgcc-file-name /clang:--rtlib=compiler-rt')) {
    [IO.File]::WriteAllText($hoPath, $hoText.Replace('/clang:-print-libgcc-file-name /clang:--rtlib=compiler-rt', '-print-libgcc-file-name --rtlib=compiler-rt'), [Text.UTF8Encoding]::new($false))
}

# Minimal static libxml2 (no iconv/lzma/zlib) for llvm-mt only
$xml2Inst = "${WorkDir}/xml2-min"
$xml2Pin = (Import-PowerShellDataFile "${repoRoot}/build/deps.psd1").libxml2
$xml2Commit = if ($xml2Pin.Commit) { $xml2Pin.Commit } else { throw 'libxml2 pin missing Commit' }
if (!(Test-Path "${xml2Inst}/lib/libxml2.lib")) {
    $xSrcDir = "${WorkDir}/xml2-src"
    $xTar = "${WorkDir}/xml2-src.tar.gz"
    log "Building minimal static libxml2 for llvm-mt ($xml2Commit)"
    if (Test-Path $xSrcDir) { Remove-Item -Recurse -Force $xSrcDir }
    New-Item -ItemType Directory -Force $xSrcDir | Out-Null
    & curl.exe -fL --retry 4 --connect-timeout 30 -sS "https://codeload.github.com/GNOME/libxml2/tar.gz/$xml2Commit" -o $xTar
    if ($LASTEXITCODE) { throw "failed to download libxml2 source" }
    & "$env:SystemRoot/System32/tar.exe" -xzf $xTar -C $xSrcDir --strip-components 1
    if ($LASTEXITCODE) { throw "failed to extract libxml2 source" }
    $xBuild = "${WorkDir}/xml2-build"
    $xml2Inst = $xml2Inst.Replace('\', '/')
    & $cmakeExe -G Ninja -S $xSrcDir -B $xBuild -DCMAKE_BUILD_TYPE=Release `
        "-DCMAKE_C_COMPILER=$LLVM0/bin/clang.exe" '-DCMAKE_C_COMPILER_TARGET=x86_64-pc-windows-msvc' `
        "-DCMAKE_LINKER=$LLVM0/bin/lld-link.exe" "-DCMAKE_AR=$LLVM0/bin/llvm-ar.exe" `
        "-DCMAKE_RANLIB=$LLVM0/bin/llvm-ranlib.exe" "-DCMAKE_RC_COMPILER=$LLVM0/bin/llvm-rc.exe" "-DCMAKE_MT=$LLVM0/bin/llvm-mt.exe" `
        '-DCMAKE_MSVC_RUNTIME_LIBRARY=MultiThreaded' "-DCMAKE_INSTALL_PREFIX=$xml2Inst" `
        '-DBUILD_SHARED_LIBS=OFF' '-DLIBXML2_WITH_PYTHON=OFF' '-DLIBXML2_WITH_TESTS=OFF' '-DLIBXML2_WITH_PROGRAMS=OFF' `
        '-DLIBXML2_WITH_ICONV=OFF' '-DLIBXML2_WITH_LZMA=OFF' '-DLIBXML2_WITH_ZLIB=OFF' '-DLIBXML2_WITH_HTTP=OFF' `
        '-DLIBXML2_WITH_MODULES=OFF' '-DLIBXML2_WITH_CATALOG=OFF' '-DLIBXML2_WITH_DEBUG=OFF' '-DLIBXML2_WITH_ICU=OFF' '-DLIBXML2_WITH_HISTORY=OFF' `
        > "${WorkDir}/configure-libxml2.log" 2>&1
    if ($LASTEXITCODE) { Get-Content "${WorkDir}/configure-libxml2.log" -Tail 30 | ForEach-Object { Write-Host $_ }; throw 'libxml2 cmake configure failed' }
    & $cmakeExe --build $xBuild --parallel $Jobs > "${WorkDir}/build-libxml2.log" 2>&1
    if ($LASTEXITCODE) { Get-Content "${WorkDir}/build-libxml2.log" -Tail 30 | ForEach-Object { Write-Host $_ }; throw 'libxml2 build failed' }
    & $cmakeExe --install $xBuild >> "${WorkDir}/build-libxml2.log" 2>&1
    if ($LASTEXITCODE -or !(Test-Path "${xml2Inst}/lib/libxml2.lib")) { throw 'libxml2 install failed' }
    Remove-Item -Recurse -Force -ErrorAction Ignore $xSrcDir, $xBuild, $xTar
}

function Invoke-CMakeBuild($name, $dir, $extraArgs, $buildTargets) {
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
        '-DLLVM_ENABLE_LIBXML2=FORCE_ON',
        '-DLLVM_USE_STATIC_LIBXML2=ON',
        "-DLIBXML2_INCLUDE_DIR=${xml2Inst}/include/libxml2",
        "-DLIBXML2_LIBRARY=${xml2Inst}/lib/libxml2.lib",
        "-DLIBXML2_STATIC_LIBRARY=${xml2Inst}/lib/libxml2.lib",
        '-DCMAKE_DISABLE_FIND_PACKAGE_PkgConfig=TRUE',
        '-DLLVM_ENABLE_ZLIB=FORCE_ON',
        "-DZLIB_INCLUDE_DIR=${PREFIX}/include",
        "-DZLIB_LIBRARY_RELEASE=${PREFIX}/lib/z.lib",
        "-DZLIB_LIBRARY_DEBUG=${PREFIX}/lib/z.lib",
        '-DLLVM_ENABLE_ZSTD=FORCE_ON',
        "-Dzstd_INCLUDE_DIR=${PREFIX}/include",
        "-Dzstd_LIBRARY=${PREFIX}/lib/zstd.lib",
        '-DLLVM_ENABLE_RPMALLOC=OFF',
        '-DLLVM_INSTALL_TOOLCHAIN_ONLY=ON',
        '-DCLANG_DEFAULT_LINKER=lld',
        '-DCOMPILER_RT_BUILD_BUILTINS=OFF',
        '-DCOMPILER_RT_BUILD_PROFILE=OFF',
        "-DCMAKE_INSTALL_PREFIX=${WorkDir}/out-$name"
    )
    $allArgs = @($base + $extraArgs)
    $hasCF = $false; $hasLD = $false
    for ($i = 0; $i -lt $allArgs.Count; $i++) {
        if ($allArgs[$i].StartsWith('-DCMAKE_C_FLAGS=') -or $allArgs[$i].StartsWith('-DCMAKE_CXX_FLAGS=')) { $allArgs[$i] += ' -DLIBXML_STATIC'; $hasCF = $true }
        if ($allArgs[$i].StartsWith('-DCMAKE_EXE_LINKER_FLAGS=')) { $allArgs[$i] += ' -lbcrypt -Wl,/stack:33554432'; $hasLD = $true }
    }
    if (!$hasCF) { $allArgs += '-DCMAKE_C_FLAGS=-DLIBXML_STATIC', '-DCMAKE_CXX_FLAGS=-DLIBXML_STATIC' }
    if (!$hasLD) { $allArgs += "-DCMAKE_EXE_LINKER_FLAGS=-L${PREFIX}/lib -fuse-ld=lld -fms-runtime-lib=static -lbcrypt -Wl,/stack:33554432" }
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

$expectedExes = @('clang', 'clang++', 'lld-link', 'llvm-ar', 'llvm-lib', 'llvm-nm', 'llvm-ranlib', 'llvm-strip', 'llvm-rc', 'llvm-mt', 'llvm-profdata', 'llvm-strings', 'llvm-objcopy', 'llvm-objdump', 'llvm-dlltool', 'llvm-readobj', 'llvm-link', 'opt')
function Copy-ToolchainExtras($buildDir, $toDir, [switch]$AllowBootstrapFallback) {
    New-Item -ItemType Directory -Force "${toDir}/bin" | Out-Null
    foreach ($exe in Get-ChildItem "${buildDir}/bin" -Filter '*.exe' -File -ErrorAction Ignore) {
        Copy-Item -Force $exe.FullName "${toDir}/bin"
    }
    foreach ($dll in Get-ChildItem "${buildDir}/bin" -Filter '*.dll' -File -ErrorAction Ignore) {
        Copy-Item -Force $dll.FullName "${toDir}/bin"
    }
    if ($AllowBootstrapFallback) {
        foreach ($tool in $expectedExes) {
            if (!(Test-Path "${toDir}/bin/$tool.exe") -and (Test-Path "$LLVM0/bin/$tool.exe")) {
                Copy-Item -Force "$LLVM0/bin/$tool.exe" "${toDir}/bin/$tool.exe"
            }
        }
    } else {
        foreach ($tool in $expectedExes) {
            if (!(Test-Path "${toDir}/bin/$tool.exe")) { throw "final stage did not build expected tool: $tool.exe" }
        }
    }
    foreach ($destRoot in @($buildDir, $toDir)) {
        if ((Test-Path "${buildDir}/lib/clang") -and ($destRoot -ne $buildDir)) {
            New-Item -ItemType Directory -Force "${destRoot}/lib" | Out-Null
            Copy-Item -Recurse -Force "${buildDir}/lib/clang" "${destRoot}/lib/"
        }
        $sRtDir = (Get-ChildItem "${destRoot}/lib/clang" -Directory -ErrorAction Ignore | Sort-Object Name -Descending | Select-Object -First 1).FullName
        if ($AllowBootstrapFallback -and $sRtDir) {
            $winDir = "${sRtDir}/lib/windows"
            $gnuDir = "${sRtDir}/lib/x86_64-pc-windows-msvc"
            New-Item -ItemType Directory -Force $winDir, $gnuDir | Out-Null
            $rtPairs = @(
                @('clang_rt.builtins-x86_64.lib', 'clang_rt.builtins.lib'),
                @('clang_rt.profile-x86_64.lib', 'clang_rt.profile.lib')
            )
            foreach ($pair in $rtPairs) {
                $rtFile = Join-Path $rtLibDir $pair[0]
                if (Test-Path $rtFile) {
                    if (!(Test-Path "$winDir/$($pair[0])")) { Copy-Item -Force $rtFile "$winDir/$($pair[0])" }
                    if (!(Test-Path "$gnuDir/$($pair[1])")) { Copy-Item -Force $rtFile "$gnuDir/$($pair[1])" }
                }
            }
        }
    }
}

# Stage 1: bootstrap release compiler with MSVC CRT /MT (skipped if Stage 0 already matches $Version unless -FullBootstrap)
$s1Dir = "${WorkDir}/stage1"
$s1Inst = "${WorkDir}/out-stage1"
$llvm0Ver = if (Test-Path "${LLVM0}/.version") { (Get-Content -Raw "${LLVM0}/.version").Trim() } else { '' }
$useStage0 = (!$FullBootstrap) -and ($llvm0Ver -eq $Version)

if ($useStage0) {
    log "Stage 0 already matches LLVM $Version; skipping Stage 1 bootstrap"
    $s1Bin = "${LLVM0}/bin"
    $llvm0Rt = (Get-ChildItem "${LLVM0}/lib/clang" -Directory | Sort-Object Name -Descending | Select-Object -First 1).FullName
    New-Item -ItemType Directory -Force "${llvm0Rt}/lib/x86_64-pc-windows-msvc" | Out-Null
    Copy-Item -Force "${rtLibDir}/clang_rt.profile-x86_64.lib" "${llvm0Rt}/lib/x86_64-pc-windows-msvc/clang_rt.profile.lib"
    Copy-Item -Force "${rtLibDir}/clang_rt.builtins-x86_64.lib" "${llvm0Rt}/lib/x86_64-pc-windows-msvc/clang_rt.builtins.lib"
    $commonProf = @(
        "-DCMAKE_C_COMPILER=${s1Bin}/clang.exe",
        "-DCMAKE_CXX_COMPILER=${s1Bin}/clang++.exe",
        '-DCMAKE_C_COMPILER_TARGET=x86_64-pc-windows-msvc',
        '-DCMAKE_CXX_COMPILER_TARGET=x86_64-pc-windows-msvc'
    )
} else {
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
    Invoke-CMakeBuild 'stage1' $s1Dir $stage1Flags @('clang', 'lld', 'llvm-tblgen', 'clang-tblgen', 'llvm-profdata')
    Copy-ToolchainExtras $s1Dir $s1Inst -AllowBootstrapFallback
    if (!$KeepStages) { Remove-Item -Recurse -Force -ErrorAction Ignore $s1Dir }
    $s1Bin = "${s1Inst}/bin"
    $commonProf = @(
        "-DCMAKE_C_COMPILER=${s1Bin}/clang.exe",
        "-DCMAKE_CXX_COMPILER=${s1Bin}/clang++.exe",
        '-DCMAKE_C_COMPILER_TARGET=x86_64-pc-windows-msvc',
        '-DCMAKE_CXX_COMPILER_TARGET=x86_64-pc-windows-msvc',
        "-DLLVM_NATIVE_TOOL_DIR=${s1Bin}"
    )
}
$profdataExe = "${s1Bin}/llvm-profdata.exe"

# Stage 2: IR-instrumented compiler built by stage-1 (or matching stage-0) clang
$s2Dir = "${WorkDir}/stage2-instrumented"
$profDir = "${WorkDir}/profiles"
$stage2Flags = $commonProf + @(
    '-DLLVM_BUILD_INSTRUMENTED=IR',
    "-DLLVM_PROFILE_DATA_DIR=$profDir",
    '-DLLVM_PARALLEL_LINK_JOBS=2',
    '-DCMAKE_C_FLAGS=-O3 -flto=thin -fms-runtime-lib=static -D_CRT_SECURE_NO_WARNINGS -Wno-everything',
    '-DCMAKE_CXX_FLAGS=-O3 -flto=thin -fms-runtime-lib=static -D_CRT_SECURE_NO_WARNINGS -Wno-everything',
    "-DCMAKE_EXE_LINKER_FLAGS=-L${PREFIX}/lib -fuse-ld=lld -flto=thin -fms-runtime-lib=static",
    "-DCMAKE_SHARED_LINKER_FLAGS=-fuse-ld=lld -flto=thin -fms-runtime-lib=static"
)
Invoke-CMakeBuild 'stage2' $s2Dir $stage2Flags @('clang', 'lld', 'opt', 'llvm-readobj', 'llvm-lib', 'llvm-ar', 'llvm-ranlib', 'llvm-nm', 'llvm-rc', 'llvm-mt', 'llvm-strip', 'llvm-strings', 'llvm-objdump', 'llvm-objcopy', 'llvm-dlltool')

$s2Inst = "${WorkDir}/out-stage2"
Copy-ToolchainExtras $s2Dir "${s2Inst}" -AllowBootstrapFallback
if (!$KeepStages) { Remove-Item -Recurse -Force -ErrorAction Ignore $s2Dir }

$profData = "${WorkDir}/llvm.profdata"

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
# msys junctioned from host to reuse staged host shell; shim is created per-root so training wrappers point at trainLlvm
foreach ($d in 'msys') {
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

$env:PATH = "${LLVM0}/bin;${OPT}/cmake/bin;${OPT}/ninja;${OPT}/python;${OPT}/nasm;" + $env:PATH
$env:LLVM_PROFILE_FILE = "${profDir}/train_%8m.profraw"
$trainArgs = @('--root', $trainRoot, '--llvm', $trainLlvm, '--jobs', '2', '--inner', "$([Math]::Max(2, [int]($Jobs / 2)))", '--no-native')
if ($TrainOnly) { $trainArgs += @('--only', $TrainOnly) }
log "Training PGO on native project build (only=$(if ($TrainOnly) { $TrainOnly } else { 'all' }))"
& pwsh -NoProfile -ExecutionPolicy Bypass -File "${repoRoot}/build/build.ps1" @trainArgs
if ($LASTEXITCODE) { throw "instrumented training build failed ($LASTEXITCODE)" }
Remove-Item Env:LLVM_PROFILE_FILE -ErrorAction Ignore

$rawFiles = @(Get-ChildItem -Path $profDir -Filter '*.profraw' -File -ErrorAction Ignore | ForEach-Object FullName)
log "Collected $($rawFiles.Count) .profraw profile files"
if ($rawFiles.Count -lt 1) { throw "no profraw files generated" }
$profList = "${WorkDir}/profraw.list"
[IO.File]::WriteAllLines($profList, $rawFiles, [Text.UTF8Encoding]::new($false))
& $profdataExe merge --sparse=true --input-files="$profList" -output="$profData"
if ($LASTEXITCODE) { throw "llvm-profdata merge failed ($LASTEXITCODE)" }
log "Merged profile size: $((Get-Item $profData).Length) bytes"

if (!$KeepStages) {
    Remove-Item -Recurse -Force -ErrorAction Ignore $s2Inst, $trainRoot, $trainLlvm, $profDir, $profList
}

# Stage 3: final PGO-optimized compiler
$s3Dir = "${WorkDir}/stage3-pgo"
$stage3Flags = $commonProf + @(
    "-DLLVM_PROFDATA_FILE=$profData",
    '-DLLVM_PARALLEL_LINK_JOBS=2',
    '-DCMAKE_C_FLAGS=-O3 -flto=thin -fms-runtime-lib=static -D_CRT_SECURE_NO_WARNINGS -Wno-everything -Wno-backend-plugin',
    '-DCMAKE_CXX_FLAGS=-O3 -flto=thin -fms-runtime-lib=static -D_CRT_SECURE_NO_WARNINGS -Wno-everything -Wno-backend-plugin',
    "-DCMAKE_EXE_LINKER_FLAGS=-L${PREFIX}/lib -fuse-ld=lld -flto=thin -fms-runtime-lib=static",
    "-DCMAKE_SHARED_LINKER_FLAGS=-fuse-ld=lld -flto=thin -fms-runtime-lib=static"
)
$finalTools = @('clang', 'clang++', 'lld', 'lld-link', 'llvm-ar', 'llvm-lib', 'llvm-nm', 'llvm-ranlib', 'llvm-strip', 'llvm-rc', 'llvm-mt', 'llvm-profdata', 'llvm-strings', 'llvm-objcopy', 'llvm-objdump', 'llvm-dlltool', 'llvm-readobj', 'llvm-link', 'opt', 'llvm-config', 'llvm-tblgen', 'clang-tblgen')
Invoke-CMakeBuild 'stage3' $s3Dir $stage3Flags $finalTools

$s3Inst = "${WorkDir}/out-stage3"
Copy-ToolchainExtras $s3Dir "${s3Inst}"
if (!$KeepStages) { Remove-Item -Recurse -Force -ErrorAction Ignore $s3Dir, $s1Inst }

# compiler-rt builtins + profile runtime compiled from source by final PGO clang (no stage-0 runtime libs)
$crtBuild = "${WorkDir}/crt-build"
$crtOut = "${WorkDir}/crt-out"
$s3Bin = "${s3Inst}/bin"
log "Building compiler-rt builtins and profile runtime with final PGO clang"
& $cmakeExe -G Ninja -S "${srcDir}/compiler-rt" -B $crtBuild `
    -DCMAKE_BUILD_TYPE=Release `
    "-DCMAKE_C_COMPILER=${s3Bin}/clang.exe" "-DCMAKE_CXX_COMPILER=${s3Bin}/clang++.exe" `
    '-DCMAKE_C_COMPILER_TARGET=x86_64-pc-windows-msvc' '-DCMAKE_CXX_COMPILER_TARGET=x86_64-pc-windows-msvc' `
    "-DCMAKE_LINKER=${s3Bin}/ld.lld.exe" "-DCMAKE_AR=${s3Bin}/llvm-ar.exe" `
    "-DCMAKE_RANLIB=${s3Bin}/llvm-ranlib.exe" "-DCMAKE_RC_COMPILER=${s3Bin}/llvm-rc.exe" "-DCMAKE_MT=${s3Bin}/llvm-mt.exe" `
    "-DLLVM_COMMON_CMAKE_UTILS=${srcDir}/cmake" -DCMAKE_MSVC_RUNTIME_LIBRARY=MultiThreaded `
    '-DCMAKE_C_FLAGS=-O3 -fms-runtime-lib=static' '-DCMAKE_CXX_FLAGS=-O3 -fms-runtime-lib=static' `
    "-DCMAKE_INSTALL_PREFIX=${crtOut}" `
    '-DCOMPILER_RT_BUILD_BUILTINS=ON' '-DCOMPILER_RT_BUILD_PROFILE=ON' `
    '-DCOMPILER_RT_BUILD_SANITIZERS=OFF' '-DCOMPILER_RT_BUILD_XRAY=OFF' `
    '-DCOMPILER_RT_BUILD_LIBFUZZER=OFF' '-DCOMPILER_RT_BUILD_MEMPROF=OFF' `
    '-DCOMPILER_RT_BUILD_ORC=OFF' '-DCOMPILER_RT_BUILD_GWP_ASAN=OFF' '-DCOMPILER_RT_BUILD_CTX_PROFILE=OFF' `
    > "${WorkDir}/configure-crt.log" 2>&1
if ($LASTEXITCODE) { Get-Content "${WorkDir}/configure-crt.log" -Tail 30 | ForEach-Object { Write-Host $_ }; throw 'compiler-rt cmake configure failed' }
& $cmakeExe --build $crtBuild --parallel $Jobs > "${WorkDir}/build-crt.log" 2>&1
if ($LASTEXITCODE) { Get-Content "${WorkDir}/build-crt.log" -Tail 30 | ForEach-Object { Write-Host $_ }; throw 'compiler-rt build failed' }
& $cmakeExe --install $crtBuild >> "${WorkDir}/build-crt.log" 2>&1
if ($LASTEXITCODE) { throw 'compiler-rt install failed' }

$s3RtDir = (Get-ChildItem "${s3Inst}/lib/clang" -Directory | Sort-Object Name -Descending | Select-Object -First 1).FullName
foreach ($sub in 'lib/windows', 'lib/x86_64-pc-windows-msvc') { New-Item -ItemType Directory -Force "${s3RtDir}/${sub}" | Out-Null }
Copy-Item -Force "${crtOut}/lib/windows/clang_rt.builtins-x86_64.lib" "${s3RtDir}/lib/windows/clang_rt.builtins-x86_64.lib"
Copy-Item -Force "${crtOut}/lib/windows/clang_rt.profile-x86_64.lib" "${s3RtDir}/lib/windows/clang_rt.profile-x86_64.lib"
Copy-Item -Force "${crtOut}/lib/windows/clang_rt.builtins-x86_64.lib" "${s3RtDir}/lib/x86_64-pc-windows-msvc/clang_rt.builtins.lib"
Copy-Item -Force "${crtOut}/lib/windows/clang_rt.profile-x86_64.lib" "${s3RtDir}/lib/x86_64-pc-windows-msvc/clang_rt.profile.lib"
if (!$KeepStages) { Remove-Item -Recurse -Force -ErrorAction Ignore $crtBuild, $crtOut }

# Validate final PGO compiler
$verOut = & "${s3Inst}/bin/clang.exe" --version 2>&1
log "Final compiler: $verOut"
$trainHello = "${WorkDir}/pgo-smoke.cpp"
[IO.File]::WriteAllText($trainHello, "#include <cstdio>`n#include <vector>`n#include <algorithm>`nint main(){ std::vector<int> v{5,3,1,4}; std::sort(v.begin(), v.end()); std::printf(`"%d\n`", v[0]); return v[0]-1; }`n", [Text.UTF8Encoding]::new($false))
& "${s3Inst}/bin/clang++.exe" -O2 -fuse-ld=lld -fms-runtime-lib=static $trainHello -o "${WorkDir}/pgo-smoke.exe"
if ($LASTEXITCODE) { throw "PGO compiler failed to compile smoke program" }
& "${WorkDir}/pgo-smoke.exe"
if ($LASTEXITCODE) { throw "PGO-compiled smoke binary failed at runtime" }

# Self-contained archive in the layout build.ps1 --llvm expects (<dir>/bin/clang.exe)
$pkgName = "llvm-pgo-$Version-win64"
$pkgDir = "${WorkDir}/pkg/${pkgName}"
if (Test-Path "${WorkDir}/pkg") { Remove-Item -Recurse -Force "${WorkDir}/pkg" }
New-Item -ItemType Directory -Force $pkgDir | Out-Null
Copy-Item -Recurse -Force "${s3Inst}/*" $pkgDir/

$manifest = [ordered]@{
    llvmVersion = $Version
    tag = $ref
    sourceCommit = (git ls-remote https://github.com/llvm/llvm-project.git "refs/tags/$ref" | ForEach-Object { ($_ -split '\s+')[0] } | Select-Object -First 1)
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
    $sevenZip = "${OPT}/tools-bin/7za.exe"
    if (!(Test-Path $sevenZip)) {
        New-Item -ItemType Directory -Force "${OPT}/tools-bin" | Out-Null
        $zTmp = "${WorkDir}/7z-stage"
        Remove-Item -Recurse -Force -ErrorAction Ignore $zTmp
        New-Item -ItemType Directory -Force $zTmp | Out-Null
        try {
            $zBody = & curl.exe -fsSL 'https://github.com/ip7z/7zip/releases/latest'
            if ($LASTEXITCODE) { throw 'failed to resolve latest 7-Zip release' }
            $zm = [regex]::Match(($zBody -join "`n"), '/releases/tag/(\d+\.\d+)')
            if (!$zm.Success) { throw 'could not parse 7-Zip release version' }
            $zVer = $zm.Groups[1].Value
            $zCompact = $zVer -replace '\.', ''
            & curl.exe -fsSL "https://github.com/ip7z/7zip/releases/download/${zVer}/7zr.exe" -o "${zTmp}/7zr.exe"
            if ($LASTEXITCODE) { throw 'failed to download 7zr.exe' }
            & curl.exe -fsSL "https://github.com/ip7z/7zip/releases/download/${zVer}/7z${zCompact}-extra.7z" -o "${zTmp}/7z-extra.7z"
            if ($LASTEXITCODE) { throw 'failed to download 7z-extra.7z' }
            & "${zTmp}/7zr.exe" e -y "-o${zTmp}" "${zTmp}/7z-extra.7z" 'x64/7za.exe' | Out-Null
            if ($LASTEXITCODE -or !(Test-Path "${zTmp}/7za.exe")) { throw 'failed to extract x64/7za.exe' }
            Move-Item -Force "${zTmp}/7za.exe" $sevenZip
        } finally {
            Remove-Item -Recurse -Force -ErrorAction Ignore $zTmp
        }
    }
    Push-Location "${WorkDir}/pkg"
    try {
        & $sevenZip a -mx9 -m0=LZMA:d=256m -ms=on -mmt=2 "${artDir}/${pkgName}.7z" $pkgName | Out-Host
        if ($LASTEXITCODE -or !(Test-Path "${artDir}/${pkgName}.7z")) { throw "7z archive creation failed" }
    } finally { Pop-Location }
    $sums = @(Get-FileHash "${artDir}/${pkgName}.7z" -Algorithm SHA256 | ForEach-Object { "$($_.Hash.ToLowerInvariant())  $(Split-Path -Leaf $_.Path)" })
    $sums | Set-Content "${artDir}/llvm-pgo-checksums.sha256" -Encoding ascii
    log "Packaged LLVM PGO toolchain into $artDir"
}

if (!$KeepStages) {
    foreach ($d in @($s1Dir, $s1Inst, $s2Dir, $s2Inst, $trainRoot, $s3Dir, $trainLlvm, $profDir)) {
        Remove-Item -Recurse -Force -ErrorAction Ignore $d
    }
}

if ($env:GITHUB_OUTPUT) {
    "version=$Version" | Add-Content $env:GITHUB_OUTPUT
    "stage_dir=$pkgDir" | Add-Content $env:GITHUB_OUTPUT
}
log "Done."
