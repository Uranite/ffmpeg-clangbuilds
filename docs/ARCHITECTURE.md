# ffmpeg-llvm Native Windows Build Architecture

## Why this works without MSYS2 or MinGW

Historically, native-Windows FFmpeg builds came in two flavours:

1. **MSVC `cl.exe` via `msbuild`** (FFmpeg's `msvc` toolchain): uses MSVC headers/libs and `--toolchain=msvc`, which forces `clang-cl`/`cl` flag syntax inside `configure` and breaks many third-party packages that assume `-Wl,`, `-pthread`, or GCC flags.
2. **MinGW cross builds** (BtbN / `FFmpeg-Builds-SVT-AV1-Tritium`): uses MinGW-w64 headers, MinGW CRT and `libgcc`/`libstdc++`/`winpthread`, built in Linux Docker containers.

ffmpeg-llvm takes a **third path** (the `xav` approach):

### 1. Compiler: LLVM from GitHub Releases

`build/toolchain.ps1` downloads `clang+llvm-<ver>-x86_64-pc-windows-msvc.tar.zst` from `https://github.com/llvm/llvm-project/releases` and unpacks only the bin/LLVM runtime pieces it needs into `<root>/opt/llvm`.

We invoke **`clang`** and **`clang++`** (the GNU-compatible driver mode), *not* `clang-cl`:

- They natively target `x86_64-pc-windows-msvc` (LLVM's Windows build default triple).
- They accept `-O3`, `-fms-runtime-lib=static`, `-fuse-ld=lld`, `-I...`, `-L...`, `-lfoo`, `-fPIC`, `-D...` — the same flag dialect CMake's `Clang` compiler ID and Meson's `clang` compiler backend expect, and the same dialect that worked in local end-to-end FFmpeg `configure`/`make`/`llvm-ar`/`lld-link` verification.
- `-fms-runtime-lib=static` instructs clang's driver to select the static MSVC CRT (`libcmt.lib` / `libcpmt.lib` via linker directives `#pragma comment(lib, ...)` / `--dependent-lib=libcmt`), and `--target=x86_64-pc-windows-msvc` guarantees COFF objects with MSVC ABI and symbol decoration (no leading underscore on x86_64, `__imp_` for imports).

### 2. CRT & STL without Visual Studio installation

From `https://aka.ms/vs/17/release/channel` -> `VisualStudio.vsman`, the script extracts:

- `Microsoft.VC.<ver>.CRT.Headers.base`
- `Microsoft.VC.<ver>.CRT.x64.Desktop.base`
- `Microsoft.VC.<ver>.CRT.x64.Store.base`
- `Microsoft.VC.<ver>.Tools.HostX64.TargetX64.base` (contains `nmake.exe` for OpenSSL)
- `Microsoft.VC.<ver>.Tools.HostX64.TargetX64.Res.base`

into `<root>/opt/msvc` (headers under `include/`, libraries under `lib/x64/`, host binaries under `bin/Hostx64/x64/`).

For MSVC C++ static runtime symbols, `libcpmt.lib`, `libconcrt.lib` and `libvcruntime.lib` are copied into `<root>/prefix/lib` as `cpmt.lib`, `concrt.lib` and `vcruntime.lib`. Host `shim/clang` and `shim/clang++` wrappers (first on `PATH` inside MSYS) rewrite any literal `-lstdc++` to `-lcpmt -lconcrt` before invoking LLVM's real `clang`/`clang++` — necessary because clang's driver otherwise translates `-lstdc++` into the MinGW-only `-Z-reserved-lib-stdc++` linker flag, producing an `lld-link: warning: ignoring unknown argument` that FFmpeg's `configure` explicitly treats as a link failure. `Normalize-PcFile` additionally drops `-lstdc++` from `.pc` files. This links the **MSVC STL** statically with zero `MSVCP140.dll`/`vcruntime140.dll` runtime imports.

### 3. Windows SDK from NuGet

`Microsoft.Windows.SDK.CPP` (headers: `c/Include/<ver>/{ucrt,um,shared,winrt}`) and `Microsoft.Windows.SDK.CPP.x64` (libraries: `c/{ucrt,um}/x64/*.lib`) are unpacked from nuget.org into `<root>/opt/winsdk`.

`INCLUDE` and `LIB` point to:

```
INCLUDE = <msvc>/include; <winsdk>/include/{ucrt,um,shared,winrt}; <prefix>/include
LIB     = <msvc>/lib/x64; <winsdk>/lib/{ucrt,um}/x64; <prefix>/lib
```

Clang's builtin resource directory (`<llvm>/lib/clang/<ver>/include` and `.../lib/windows/clang_rt.builtins-x86_64.lib`) supplies compiler builtins; `clang` links `clang_rt.builtins-x86_64.lib` automatically on `x86_64-pc-windows-msvc`.

### 4. Host `sh` and `make` vs target toolchain

Some upstreams only ship `./configure` + `Makefile` (`x264`, `libvpx`, `ffmpeg` itself, `xz`, `libxml2` if using autotools, `libunibreak`, `libtheora`, etc.). FFmpeg's `configure` is an 11,000-line POSIX shell script.

To run them without MSYS2 or MinGW target environments:

- We stage a **private** POSIX runtime into `<root>/msys` (`sh.exe`, `bash.exe`, `sed`, `grep`, `awk`, `perl`, `m4`, `autoconf`, `automake`, `libtool`, `make`, plus gettext `.m4` macros) using Git for Windows' `usr` tree and a few MSYS2 `.pkg.tar.zst` host packages. `etc/fstab` mounts only `none / cygdrive binary,posix=0,noacl,user` — there is no MinGW toolchain and no `/mingw64` tree.
- A `<root>/shim` directory prepended to `PATH` redirects `ar`, `ranlib`, `nm`, `strip`, `strings`, `objdump`, `dlltool` and `ld` to `llvm-ar`, `llvm-ranlib`, `llvm-nm`, `llvm-strip`, `llvm-strings`, `llvm-objdump`, `llvm-dlltool` and `lld-link`, maps `windres`/`rc` to `llvm-rc`, and provides the `clang`/`clang++` `-lstdc++` filter wrappers.
- `pkg-config` is the **native Windows `pkgconf.exe`** (`<root>/opt/pkgconf/bin/pkg-config.exe`, a native MSVC binary, not an MSYS binary), so `-L` and `-I` paths are emitted verbatim as native paths without MSYS path conversion. `PKG_CONFIG_PATH` and `PKG_CONFIG_LIBDIR` point **only** to `<root>/prefix/lib/pkgconfig`.
- Because `configure` checks `--host` to set `SYS=WINDOWS`, we pass `--build=x86_64-w64-mingw32 --host=x86_64-w64-mingw32` where `uname` says `MINGW64_NT` while `CC=clang` still compiles MSVC-ABI COFF objects against MSVC/UCRT headers.
- Empty stub `m.lib`/`dl.lib`/`pthread.lib` archives (`llvm-lib -llvmlibempty`) sit in `<prefix>/lib` so autotools probes that unconditionally append `-lm`/`-ldl`/`-lpthread` succeed; real math symbols come from `ucrt.lib`, real threading from Win32, and `pthread.lib` satisfies no symbols of its own. FFmpeg's native `w32threads` backend is selected automatically.
- `Finish-PrefixAll` normalizes every `.pc` file in the prefix (`prefix`/`libdir`/`includedir` variables, `foo.lib` → `-lfoo` tokens, dropping `-lstdc++`/`-lpthread`/`-lm`/`-ldl`/`-lmingw*`, merging `Cflags.private` `-D` defines into `Cflags`, and rewriting absolute `X:/.../lib` and `X:/.../include` flags to `${libdir}`/`${includedir}` so relocated or consolidated prefixes never point back to an old build directory).

### 5. FFmpeg `configure` flags

```
--target-os=win32 --arch=x86_64
--cc=clang --cxx=clang++ --ar=llvm-ar --nm=llvm-nm --ranlib=llvm-ranlib --strip=llvm-strip
--extra-cflags="-O3 -fms-runtime-lib=static -D_CRT_SECURE_NO_WARNINGS ... -I<prefix>/include"
--extra-ldflags="-L<prefix>/lib -fuse-ld=lld -fms-runtime-lib=static"
--pkg-config-flags=--static
```

FFmpeg is built in-tree inside `<root>/src/ffmpeg` (`build_ffmpeg` cds into the checkout before running `sh ./configure`), so `SRC_PATH` is `.` and never receives MSYS `/c/...` or `/d/...` mount paths. `pkgconf` runs as a native Windows binary and emits native paths directly to `lld-link`.

Post-link, `llvm-readobj --coff-imports ffmpeg.exe` is asserted to contain only Windows system DLLs.

### 6. Host build-time helper tools vs target libraries

A few upstream build systems execute code generators *while* building for the target (for example Fontconfig runs `gperf` on its alias table). To keep the target toolchain strictly MSVC-only without ever linking MSYS/POSIX emulation code into target libraries:

- Host-only helper binaries (`gperf.exe`, plus the MSYS runtime DLLs it needs to start) live in `<root>/opt/tools-bin` and `<root>/msys/usr/bin`. They are invoked by `make`/`ninja` as build-host executables.
- Their outputs are plain text/C source files compiled by `clang` for `x86_64-pc-windows-msvc`. `Finish-Stage` removes `.exe`/`.dll`/`.pdb` files from `<root>/prefix/bin` and `finish` removes `*.la` and `*.dll.a` files everywhere in the prefix.

### 7. Windows/POSIX portability shims (no mingw/pthread DLLs)

Several libraries assume POSIX APIs that UCRT omits; ffmpeg-llvm patches or provides small native Win32 implementations compiled into the library itself:

- `libvmaf`: VMAF's threading path uses `pthread_*` calls; ffmpeg-llvm compiles a small Win32 `CRITICAL_SECTION`/`CONDITION_VARIABLE`/`_beginthreadex` shim with **namespace-isolated symbols** (`wf_pthread_create`/`wf_pthread_detach` via header `#define`s, mutex/cond as `static inline`) and merges it into `vmaf.lib`. The `wf_` prefix avoids duplicate-symbol collisions with `librist`, which embeds its own `contrib/pthread-shim.c` (`pthread_create`/`pthread_detach`).
- `aribb24`: replaces `<unistd.h>` with `<io.h>` and supplies a tiny `asprintf` helper folded into `aribb24.lib`.
- `LCEVCdec`: replaces MSVC-only `_div128` with clang `__uint128_t` arithmetic and passes `-DNOMINMAX`.
- `openal-soft`: disables C++20 modules (`ALSOFT_ENABLE_MODULES=OFF`, since slim LLVM release archives do not ship `clang-scan-deps`) and fixes attribute placement/narrowing diagnostics for `clang++`.
- `libdvdcss`/`libdvdread`/`libdvdnav`: pass `PATH_MAX` and disable 32-bit `off_t` static asserts on UCRT, provide minimal `sys/time.h`/`unistd.h` shims and variadic `printerrf`/`dprintf` macros for `libdvdnav`.
- `davs2`/`xavs2`/`libxvid`: patch `__GNUC__`/`_MSC_VER` dual-defined macro branches (clang defines both) to select clang's intrinsic implementations rather than MSVC `__m128i` union member access, pass `-DDAVS2_EXPORTS`/`-DXAVS2_EXPORTS` so headers don't expand to `__declspec(dllimport)` on static builds, and use MSVC SEH `__try`/`__except` in libxvid.
- `libxvid`: NASM `AFLAGS` are passed `-DNO_PREFIX -DARCH_IS_X86_64` (its `nasm.inc` otherwise defines a leading-underscore `PREFIX` when `WINDOWS` is set, producing 32-bit-style `_symbol` names on x64) and `CFLAGS` is passed on the `make` command line together with `SPECIFIC_CFLAGS=` so `-DWIN32` is not overridden.
- `libvpl`, `x265`, `libzmq`, `libssh`, `openssl`, `libcurl`, `srt`: `.pc` `Libs` include the Win32 system import libraries they call (`advapi32` for registry/crypto, `ole32` for `StringFromGUID2`, `ws2_32`/`secur32`/`crypt32`/`shell32`/`user32`/`iphlpapi` as applicable).
- `libopenmpt`, `libbluray`, `libcurl`: strip MinGW-only `-mthreads`/`-mwindows` from generated Makefiles, add missing Win32 system import libraries (`advapi32`, `shell32`, `version`, `dbghelp`) to `libbluray.pc`, and pass `LIB_EAY`/`SSL_EAY`/`OPENSSL_ROOT_DIR` to CMake so static OpenSSL discovery succeeds with clang's GNU-like driver.
- `amf` is fetched with a git **sparse checkout** (`amf/public/include` only, non-cone) because full repository archives exceed 500 MB and stall on CI runners.
- **MSYS host tools kept strictly host-side**: `gperf.exe` (for Fontconfig's code generation) and gettext `.m4` macros (`AM_GNU_GETTEXT`, `AM_ICONV_LINK` for autoreconf) run as build-host programs. Meson is given a per-process `--native-file` pointing `python` at our real staged Python (not PyInstaller's frozen `meson runpython`), and Python embed's `._pth` file is removed so Meson projects that pass `PYTHONPATH` (like libplacebo's `jinja2` submodule) work normally.
