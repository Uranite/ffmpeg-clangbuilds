# ffmpeg-clangbuilds Architecture

## Why This Works Without MSYS2 or MinGW

Native Windows FFmpeg builds have traditionally taken one of two approaches:

1. **MSVC `cl.exe` via `msbuild`** (FFmpeg's `msvc` toolchain): uses MSVC headers and libraries with `--toolchain=msvc`, which forces `clang-cl`/`cl` flag syntax inside `configure` and breaks many third-party packages that expect `-Wl,`, `-pthread`, or GCC-style flags.
2. **MinGW cross-builds**: uses MinGW-w64 headers, the MinGW CRT, and `libgcc`/`libstdc++`/`winpthread`, typically built in Linux Docker containers.

This project takes a third path: compiling natively on Windows with Clang against the Microsoft MSVC CRT and Windows SDK, with nothing installed system-wide or registered with Windows Installer.

### 1. Compiler: LLVM from GitHub Releases

`build/toolchain.ps1` downloads `clang+llvm-<ver>-x86_64-pc-windows-msvc.tar.zst` from `https://github.com/llvm/llvm-project/releases` and unpacks only the required binaries and LLVM runtime files into `<root>/opt/llvm`. Version detection automatically picks the newest release (including pre-releases) and falls back through recent releases if one omits `x86_64` Windows assets.

Builds invoke **`clang`** and **`clang++`** (the GNU-compatible driver mode) exclusively:

- They natively target `x86_64-pc-windows-msvc` (LLVM's default Windows triple).
- They accept `-O3`, `-fms-runtime-lib=static`, `-fuse-ld=lld`, `-I...`, `-L...`, `-lfoo`, and `-D...`, matching the flag dialect expected by CMake's `Clang` compiler ID, Meson's `clang` backend, and FFmpeg's `configure`/`make`/`llvm-ar`/`lld-link` pipeline.
- `-fms-runtime-lib=static` (`/MT`) instructs the driver to select the static MSVC CRT (`libcmt.lib` / `libcpmt.lib` via `#pragma comment(lib, ...)` / `--dependent-lib=libcmt`), and `--target=x86_64-pc-windows-msvc` produces COFF objects with the MSVC ABI and symbol decoration (no leading underscore on x86_64, `__imp_` for imports).

OpenSSL overrides `VC-WIN64A` via OpenSSL's `OPENSSL_LOCAL_CONFIG_DIR` target hook (a custom `CLANG-WIN64A` config in the source tree): `CC=clang`, `AR=llvm-lib`, `LD=lld-link`, `RC=llvm-rc`, `coutflag=-o `, `no-makedepend`, and `-fms-compatibility-version=19`, with `-E` replacing the template's hardcoded `/EP` for `.S` preprocessing. It builds `libcrypto.lib`/`libssl.lib` via `nmake build_libs` with `/MT` and lists `-luser32 -lz` in its `.pc` files. OpenH264 uses its `OS=mingw_nt` Makefile only for its GNU-style rule syntax (`-o`, `LLVM-lib` output via `AR_OPTS='/out:$@'`, `LIBPREFIX=` and `LIBSUFFIX=lib`), compiled by `CC=clang CXX=clang++ AR=llvm-lib` with `-fms-runtime-lib=static -fno-stack-protector`, producing MSVC COFF `/MT` objects with zero MinGW symbols.

### 2. CRT & STL Without Installing Visual Studio

From `https://aka.ms/vs/stable/channel` (`VisualStudio.vsman`), the toolchain script extracts:

- `Microsoft.VC.<ver>.CRT.Headers.base`
- `Microsoft.VC.<ver>.CRT.x64.Desktop.base`
- `Microsoft.VC.<ver>.CRT.x64.Store.base`
- `Microsoft.VC.<ver>.Tools.HostX64.TargetX64.base` (includes `nmake.exe` for OpenSSL)
- `Microsoft.VC.<ver>.Tools.HostX64.TargetX64.Res.base`

These unpack into `<root>/opt/msvc` (headers under `include/`, libraries under `lib/x64/`, host binaries under `bin/Hostx64/x64/`).

For MSVC C++ static runtime symbols, `libcpmt.lib`, `libconcrt.lib`, and `libvcruntime.lib` are copied into `<root>/prefix/lib` as `cpmt.lib`, `concrt.lib`, and `vcruntime.lib`. Host `shim/clang` and `shim/clang++` wrappers (placed ahead of LLVM on `PATH` inside MSYS) rewrite any literal `-lstdc++` to `-lcpmt -lconcrt` before invoking LLVM's `clang`/`clang++`. Without this rewrite, Clang's driver translates `-lstdc++` into the MinGW-only `-Z-reserved-lib-stdc++` linker flag, triggering an `lld-link: warning: ignoring unknown argument` that FFmpeg's `configure` treats as a link failure. `Normalize-PcFile` also strips `-lstdc++` from `.pc` files. The result links the MSVC STL statically with no `MSVCP140.dll` or `vcruntime140.dll` imports.

### 3. Windows SDK from NuGet

`Microsoft.Windows.SDK.CPP` (headers: `c/Include/<ver>/{ucrt,um,shared,winrt}`) and `Microsoft.Windows.SDK.CPP.x64` (libraries: `c/{ucrt,um}/x64/*.lib`) are unpacked from NuGet into `<root>/opt/winsdk`.

Clang discovers headers and libraries solely through `INCLUDE` and `LIB`:

```text
INCLUDE = <msvc>/include; <winsdk>/include/{ucrt,um,shared,winrt}; <prefix>/include
LIB     = <msvc>/lib/x64; <winsdk>/lib/{ucrt,um}/x64; <prefix>/lib
```

Clang's builtin resource directory (`<llvm>/lib/clang/<ver>/include` and `.../lib/windows/clang_rt.builtins-x86_64.lib`) provides compiler builtins; `clang` links `clang_rt.builtins-x86_64.lib` automatically on `x86_64-pc-windows-msvc`.

### 4. Host `sh`/`make` vs. Target Toolchain

Several upstreams only ship `./configure` and `Makefile` (`x264`, `libvpx`, `ffmpeg`, `xz`, `libxml2` when using autotools, `libunibreak`, `libtheora`, etc.), and FFmpeg's `configure` is an 11,000-line POSIX shell script. To run these without a MinGW target environment:

- A private POSIX runtime is staged into `<root>/msys` (`sh.exe`, `bash.exe`, `sed`, `grep`, `awk`, `perl`, `m4`, `autoconf`, `automake`, `libtool`, `make`, plus gettext `.m4` macros) using Git for Windows' `usr` tree and a small set of MSYS2 host `.pkg.tar.zst` packages. `etc/fstab` mounts only `none / cygdrive binary,posix=0,noacl,user`. There is no MinGW compiler, no MinGW headers, no `/mingw64` tree, and nothing in `<root>/msys` is linked into build outputs.
- `<root>/shim` is prepended to `PATH` to redirect `ar`, `ranlib`, `nm`, `strip`, `strings`, `objdump`, `dlltool`, and `ld` to `llvm-ar`, `llvm-ranlib`, `llvm-nm`, `llvm-strip`, `llvm-strings`, `llvm-objdump`, `llvm-dlltool`, and `lld-link`, map `windres`/`rc` to `llvm-rc`, and provide the `clang`/`clang++` `-lstdc++` filter wrappers.
- `pkg-config` is the native Windows `pkgconf.exe` (`<root>/opt/pkgconf/bin/pkg-config.exe`, a native MSVC binary rather than an MSYS binary), so `-L` and `-I` paths are emitted verbatim as native paths without MSYS path conversion. `PKG_CONFIG_PATH` and `PKG_CONFIG_LIBDIR` point only to `<root>/prefix/lib/pkgconfig`.
- Because `configure` checks `--host` to set `SYS=WINDOWS`, autotools builds pass `--build=x86_64-w64-mingw32 --host=x86_64-w64-mingw32` where `uname` reports `MINGW64_NT`, while `CC=clang` compiles MSVC-ABI COFF objects against MSVC/UCRT headers.
- Empty stub `m.lib`, `dl.lib`, and `pthread.lib` archives (`llvm-lib -llvmlibempty`) sit in `<prefix>/lib` so autotools probes that unconditionally append `-lm`, `-ldl`, or `-lpthread` succeed. Real math symbols come from `ucrt.lib`, threading comes from Win32, and FFmpeg selects `w32threads` automatically.
- `Finish-PrefixAll` normalizes every `.pc` file in the prefix: standardizing `prefix`/`libdir`/`includedir`, rewriting `foo.lib` to `-lfoo`, dropping `-lstdc++`, `-lpthread`, `-lm`, `-ldl`, and `-lmingw*`, merging `Cflags.private` `-D` defines into `Cflags`, and replacing absolute `X:/.../lib` and `X:/.../include` flags with `${libdir}` and `${includedir}` so relocated prefixes never point back to an old build directory.

### 5. FFmpeg `configure` Flags & Shared Variant Layout

```text
--target-os=win32 --arch=x86_64
--cc=clang --cxx=clang++ --ar=llvm-ar --nm=llvm-nm --ranlib=llvm-ranlib --strip=llvm-strip
--extra-cflags="-O3 -fms-runtime-lib=static -D_CRT_SECURE_NO_WARNINGS ... -I<prefix>/include"
--extra-ldflags="-L<prefix>/lib -fuse-ld=lld -fms-runtime-lib=static"
--pkg-config-flags=--static
```

FFmpeg is built in-tree inside `<root>/src/ffmpeg` (`build_ffmpeg` changes into the checkout before running `sh ./configure`), keeping `SRC_PATH` as `.` so MSYS `/c/...` or `/d/...` mount paths never leak into the build. `pkgconf` emits native Windows paths directly to `lld-link`.

In `*-shared` variants, FFmpeg itself is built as DLLs (`--enable-shared --disable-static`) with import libraries and headers packaged in the archive, while the ~90 third-party dependencies remain statically linked into `avcodec.dll`, `avformat.dll`, and `avfilter.dll` (x64 COFF is position-independent by default).

### 6. Host Build-Time Helper Tools vs. Target Libraries

Some upstreams run host-side code generators or build scripts while compiling for the target (for example, Fontconfig runs `gperf` on its alias table, and autoreconf uses gettext `.m4` macros such as `AM_GNU_GETTEXT` and `AM_ICONV_LINK`). To keep the target toolchain strictly MSVC-only:

- Host-only helper binaries (`gperf.exe` and the MSYS runtime DLLs it needs to launch) live in `<root>/opt/tools-bin` and `<root>/msys/usr/bin` and run strictly as build-host executables.
- Their generated text/C outputs are compiled by `clang` for `x86_64-pc-windows-msvc`.
- Meson receives a per-process `--native-file` pointing `python` at the staged Python binary (rather than PyInstaller's frozen `meson runpython`), and Python embed's `._pth` file is removed so Meson projects that set `PYTHONPATH` (such as libplacebo's `jinja2` submodule) resolve imports normally.
- `Finish-Stage` removes `.exe`, `.dll`, and `.pdb` files from `<root>/prefix/bin`, and `Finish-PrefixAll` deletes `*.la` and `*.dll.a` files across the prefix.

## Windows/POSIX Portability Shims

Several libraries assume POSIX APIs omitted by UCRT or GCC/MSVC quirks triggered when Clang defines both `__GNUC__` and `_MSC_VER`. Rather than introducing MinGW or pthread DLLs, `ffmpeg-clangbuilds` patches or embeds small native Win32 shims into the libraries themselves:

- **`libvmaf`**: compiles a Win32 `CRITICAL_SECTION`/`CONDITION_VARIABLE`/`_beginthreadex` shim with namespace-isolated symbols (`fc_pthread_create`/`fc_pthread_detach` via header `#define`s, mutex/cond as `static inline`) merged into `vmaf.lib`. The `fc_` prefix avoids symbol collisions with `librist`, which embeds its own `contrib/pthread-shim.c` (`pthread_create`/`pthread_detach`).
- **`aribb24`**: replaces `<unistd.h>` with `<io.h>` and folds a small `asprintf` helper into `aribb24.lib`.
- **`LCEVCdec`**: replaces MSVC-only `_div128` with Clang `__uint128_t` arithmetic and passes `-DNOMINMAX`.
- **`zvbi`**: `configure` requires a pthread link check with no opt-out, but the library never spawns threads (it only uses `pthread_mutex_*` and `pthread_once` for caller thread safety). ffmpeg-clangbuilds supplies `CRITICAL_SECTION`/`InitOnceExecuteOnce` shims, pre-includes `fc_pre.h` (`_stricmp`/`localtime_s` wrappers, `ssize_t`, `S_IR*`, `_WINSOCKAPI_` guard), seeds the autoconf `ac_cv_lib_*` cache vars, builds only `src` (skipping `contrib/` demos that require `getopt`/`usleep`), folds the shim objects into `zvbi.lib`, and rewrites `<pthread.h>`/`<sys/time.h>` references out of the installed `libzvbi.h`.
- **`vulkan`**: `build_vulkan` runs `clang -E -P` on `<vulkan/vulkan.h>` (resolving `#ifdef` guards and expanding `VKAPI_CALL` to `__stdcall`), extracts the active Vulkan command prototypes that have a matching `PFN_vk*` typedef, and emits a single `vk_shim.c` compiled by `clang` into `vulkan.lib` (also copied as `vulkan-1.lib`). Each wrapper lazily loads `vulkan-1.dll` on first call via `InitOnceExecuteOnce` + `LoadLibraryExA(..., LOAD_LIBRARY_SEARCH_DEFAULT_DIRS)` + `GetProcAddress`, returning `VK_ERROR_INITIALIZATION_FAILED` (for `VkResult`) or `0`/`NULL` if `vulkan-1.dll` or a specific entry point isn't present. No import library for `vulkan-1.dll` is linked, so binaries have **no `vulkan-1.dll` PE import entry** (only `KERNEL32.dll`) and still launch on systems without Vulkan installed; per-instance/device entry points are resolved dynamically via `vkGetInstanceProcAddr`.
- **`openal-soft`**: disables C++20 modules (`ALSOFT_ENABLE_MODULES=OFF` with `CMAKE_CXX_SCAN_FOR_MODULES=OFF`, avoiding C++20 module dependency scanning which requires `clang-scan-deps` and C++20 mode; modules are purely an alternative header-import mechanism in OpenAL Soft so plain C++17 `#include` builds are identical) and adjusts attribute placement and narrowing diagnostics for `clang++`.
- **`libdvdcss` / `libdvdread` / `libdvdnav`**: passes `PATH_MAX`, disables 32-bit `off_t` static asserts on UCRT, provides minimal `sys/time.h` and `unistd.h` shims, and adds variadic `printerrf`/`dprintf` macros for `libdvdnav`.
- **`davs2` / `xavs2` / `libxvid`**: patches `__GNUC__`/`_MSC_VER` dual-defined branches to select Clang intrinsics instead of MSVC `__m128i` union members, passes `-DDAVS2_EXPORTS`/`-DXAVS2_EXPORTS` to prevent `__declspec(dllimport)` on static builds, and uses MSVC SEH `__try`/`__except` in `libxvid`.
- **`libxvid` assembly**: passes `-DNO_PREFIX -DARCH_IS_X86_64` in NASM `AFLAGS` (otherwise `nasm.inc` defines a leading-underscore `PREFIX` under `WINDOWS`, generating 32-bit `_symbol` names on x64) and passes `CFLAGS` alongside `SPECIFIC_CFLAGS=` on the `make` command line so `-DWIN32` is preserved.
- **Win32 import libraries in `.pc` files**: `libvpl`, `x265`, `libzmq`, `libssh`, `openssl`, `libcurl`, and `srt` list the required Windows system libraries (`advapi32`, `ole32`, `ws2_32`, `secur32`, `crypt32`, `shell32`, `user32`, `iphlpapi` as applicable) in `Libs`.
- **`libopenmpt` / `libbluray` / `libcurl`**: strips MinGW-only `-mthreads`/`-mwindows` from generated Makefiles, adds `advapi32`, `shell32`, `version`, and `dbghelp` to `libbluray.pc`, and passes `LIB_EAY`, `SSL_EAY`, and `OPENSSL_ROOT_DIR` to CMake so static OpenSSL discovery works with Clang's GNU-style driver.
- **`amf`**: fetched via a non-cone git sparse checkout (`amf/public/include` only) because full repository archives exceed 500 MB and stall on CI runners.

## Build Script Mechanics (`build/build.ps1`)

The PowerShell driver uses:

- **Atomic staging**: toolchains unpack into `.part` directories and are atomically renamed into place upon completion.
- **Clean `PATH`**: restricts `PATH` to the staged tools, MSVC host tools needed for `nmake`, Git's `cmd`, and `System32`.
- **Parallel builds with dependency ordering**: a library only starts building once its prerequisite libraries have finished; independent libraries build concurrently in separate worker processes.
- **Drift-checked patching (`sedx`)**: applies `sed`-style anchored source replacements and throws an error if an expected anchor has moved upstream.

### Full CLI Reference

| Flag | Description |
|---|---|
| `--variant <name>` | `gpl` (default), `gpl-shared`, `lgpl`, `lgpl-shared`, `nonfree`, `nonfree-shared` |
| `--branch <ref>` | `master` (default), `release/9.1`, `release/8.1`, or a tag such as `n9.1` |
| `--no-native` | Build for generic x86-64 instead of `-march=native` |
| `--root <dir>` | Workspace root without spaces (defaults to `.build/` inside the repository) |
| `--only a,b,c` | Build only the listed libraries plus everything they depend on |
| `--skip a,b` | Skip specific dependencies in the default selection |
| `--enable a,b` / `--disable a,b` | Enable opt-in libraries (like `whisper`) or turn off specific libraries (turning off a library also skips libraries that depend on it and excludes their FFmpeg flags) |
| `--jobs N` | Concurrent dependency build processes (default: auto from CPU count) |
| `--inner N` | Parallel compile jobs per dependency process (`make -jN` / `ninja -jN`) |
| `--clean` | Wipe `prefix`, `state`, and `stage` under `--root` before building |
| `--deps-only` | Build and install dependencies into `<root>/prefix` without building FFmpeg |
| `--ffmpeg-only` | Skip building dependencies and build FFmpeg against libraries already in `<root>/prefix` |
| `--keep-going` | Keep building other libraries when one fails (skipping only those that depend on it), reporting all failures at the end |
| `--llvm <dir>` | Use a custom LLVM toolchain directory (e.g. a PGO build) instead of `<root>/opt/llvm` |
| `--update` | Re-fetch newer toolchains and refresh git trees |

## Dependencies, Exclusions & Patches

Dependency pins live in `build/deps.psd1`.

### Included Libraries

- **Video**: SVT-AV1-Tritium, dav1d, libaom (+ VMAF), libvpx, libtheora, x264, x265 (8/10/12-bit merged), rav1e, VVenC, Kvazaar, davs2, xavs2, uavs3d, LCEVCdec, OpenAPV
- **Audio & DSP**: libopus, libvorbis, LAME (`libmp3lame`), TwoLAME, OpenCore AMR, libopenmpt, game-music-emu, libsoxr, libsamplerate, rubberband (without libsndfile), FFTW3, chromaprint, OpenAL, `fdk-aac` (`nonfree` variants only, with `--enable-nonfree`)
- **Subtitles**: libass (+ FreeType, HarfBuzz, Fontconfig, FRIBIDI, libunibreak; DirectWrite enabled), libaribb24, libaribcaption, libzvbi (teletext)
- **Images & filters**: libjxl, libwebp, libzimg, libvidstab, LV2/lilv chain (plus frei0r as an opt-in dependency via `--enable frei0r` or `--only frei0r`, which bundles its plugin DLLs when built)
- **Hardware acceleration & frame servers**: `nv-codec-headers` (`ffnvcodec`, NVENC, NVDEC, CUVID), Intel `libvpl` (QSV), AMF, OpenCL (headers + static ICD loader), Vulkan (Vulkan-Headers + runtime-loaded `vulkan.lib` shim + shaderc/glslc + libplacebo D3D11/Vulkan), SDL2 (`ffplay`), AviSynth headers, VapourSynth headers
- **Networking, optical media & core**: OpenSSL, Schannel (`--enable-schannel`), SRT, libssh, librist (+ mbedTLS), libcurl (with nghttp2, nghttp3, ngtcp2, and libpsl on FFmpeg 9.1+/master), libbluray (+ libudfread), DVD-Read / DVD-Nav / libdvdcss, libxml2, xz (`--enable-lzma`), zlib, iconv, snappy, libzmq

### Excluded Components

| Component | Reason |
|---|---|
| X11 / XCB / `libX*` / `libxshmfence` / `xorg-macros`, PulseAudio, `libdrm`, `libpciaccess`, VAAPI-on-DRM | Linux/Unix display and audio infrastructure |
| `whisper.cpp` (opt-in via `--enable whisper` or `--only whisper`) | Off by default because `ggml` increases binary size and the `whisper` filter also needs separate model weight files; builds natively with CPU + OpenCL backend when enabled |
| `mingw-w64` CRT/headers/pthreads, `mingw-std-threads` | Replaced by native MSVC CRT and Win32 threads |

### Source Patches (`patches/`)

Applied automatically during the build (`git apply` via `patch_apply`):

- `patches/ffmpeg/<branch>.patch`: SVT-AV1-Tritium wrapper updates and Y4M `LENGTH=` support.
- `patches/aom/*.patch`: built-in VMAF model fallback when `CONFIG_TUNE_VMAF=1`.
- `patches/aribb24/*.patch`: default macro bytes, flush `control_time` reset, and DRCS parser fixes.

## Post-Build Verification

Before packaging, builds run two checks:

1. **COFF import audit**: runs `llvm-readobj --coff-imports` on all staged `.exe` and `.dll` binaries to verify only Windows system DLLs are imported (`KERNEL32.dll`, `WS2_32.dll`, `d3d11.dll`, etc.), with zero `libgcc`, `libstdc++-6`, `libwinpthread`, MSYS, or `vcruntime140.dll` dependencies.
2. **Smoke tests**: executes real encode/decode passes covering FFV1, AAC, SVT-AV1, rav1e, x264, and x265.

## CI & Maintenance Workflows

### Build Workflow (`.github/workflows/build.yml`)

| Trigger | Matrix |
|---|---|
| Pull request | `gpl` (`master`) |
| Schedule (weekly on Sundays at 04:37 UTC) | `gpl` on FFmpeg `master` |
| Manual (`workflow_dispatch`) | Any variant (`gpl`, `gpl-shared`, `lgpl`, `lgpl-shared`, `nonfree`, `nonfree-shared`), branch/tag (`master`, `release/9.1`, `n9.1`, etc.), with a `release` toggle (default on, publishes only when `branch` is `master` to `autobuild-...-manual` and never touches floating `latest`), plus `enable`/`disable` library lists |

Before compiling, `build.yml` checks for the newest published `llvm-pgo-<version>` release in this repository and passes it to `build.ps1 --llvm <dir>` if available, falling back to the official LLVM release otherwise.

After verification and smoke tests pass, `package_ffmpeg` writes a `.7z` archive, a `*.manifest.json` (pinned commits of all dependencies, FFmpeg commit, and Clang version), and `checksums.sha256` into `<root>/artifacts/` (`.build/artifacts/` by default). It creates the `.7z` using the standalone 64-bit `7za.exe` extracted from `ip7z/7zip` releases into `<root>/opt/tools-bin/` so packaging never depends on system packages. Every successful run uploads workflow artifacts. Scheduled runs publish to a dated `autobuild-*` release and update the floating `latest` release. Manual runs publish to `autobuild-*-manual` only when `branch` is `master` (other branches produce workflow artifacts only), without touching `latest`.

### PGO LLVM Toolchain (`.github/workflows/build-llvm-pgo.yml`)

Checks weekly (Mondays at 03:23 UTC) for a new LLVM release (including pre-releases) and rebuilds only when that versioned `llvm-pgo-<version>` release is not yet published (or when manually dispatched with `force=true`). Rebuilds run an IR PGO pipeline via `build/build-llvm-pgo.ps1` (targeting `Native`/`X86` plus `NVPTX` for CUDA device compilation, linked against MSVC `/MT` with `CLANG_DEFAULT_LINKER=lld` and portable generic x86-64 `zlib`/`zstd`). The workflow splits Stage 1/2, training, and final Stage 3 into separate jobs, passing the Stage 1/2 toolchains and merged profile as artifacts:

1. Bootstraps a stage-1 `clang` + `lld` from source using the downloaded stage-0 `clang` as the host compiler.
2. Builds an IR-instrumented (`-DLLVM_BUILD_INSTRUMENTED=IR`) `clang` + `lld` toolchain and trains it on an isolated native FFmpeg build with all default dependencies, built at `-O3` with full LTO (an optional `-TrainOnly <list>` narrows the training set) using an `%8m` profile merge pool, then merges `.profraw` files with `llvm-profdata merge --sparse --input-files`.
3. Rebuilds LLVM with `-DLLVM_PROFDATA_FILE`, smoke-tests the resulting compiler, cleans up intermediate stages incrementally to keep disk usage low, publishes `llvm-pgo-<version>`, and dispatches `build.yml` with `release=true` to publish an FFmpeg build using the new PGO toolchain.

### SVT-AV1-Tritium Auto-Updater

`.github/workflows/update-svt-av1-tritium.yml` checks `Uranite/svt-av1-tritium` (`main`) daily, updates the commit pin in `build/deps.psd1`, verifies Windows compilation, commits the bump, and dispatches `build.yml`.

Manual update commands:

```powershell
./util/update-svtav1.ps1 -Ref main -DryRun
./util/update-svtav1.ps1 -Ref main -Commit -Push
```
