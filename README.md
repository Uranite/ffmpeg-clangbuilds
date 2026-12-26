# ffmpeg-llvm

**100% native Windows builds of FFmpeg, produced by a GitHub Actions workflow running on `windows-latest`.**

No MSYS2 toolchain. No MinGW CRT. No cross-compiling from Linux. No WSL2, no Docker, no virtual machines.

Every library and FFmpeg itself is compiled **natively on Windows** with **LLVM from LLVM's official GitHub releases** (`clang`, `clang++`, `lld-link`, `llvm-ar`, `llvm-lib`, `llvm-rc`), linked against the **Microsoft MSVC CRT** and **Windows SDK headers & libraries** unpacked directly from Microsoft's official distribution packages.

---

## Highlights

- **LLVM via GitHub Releases** (`llvm/llvm-project` releases): self-contained `clang` + `clang++` + `lld-link` + LLVM binutils archive, not an installed Visual Studio toolchain. The compiler discovers MSVC headers/libs purely through `INCLUDE` and `LIB` environment variables.
- **MSVC CRT & Windows SDK from Microsoft's own packages** (xav's method):
  - CRT headers and static libraries (`libcmt.lib`, `libcpmt.lib`, `libconcrt.lib`, etc.) come from `Microsoft.VC.*.CRT.*` and `Microsoft.VC.*.Tools.HostX64.TargetX64.*` `.vsix` payloads referenced by Microsoft's `aka.ms/vs/17/release/channel` manifest.
  - Windows SDK headers and UCRT/UM x64 import libraries come from `Microsoft.Windows.SDK.CPP` and `Microsoft.Windows.SDK.CPP.x64` NuGet packages.
  - Nothing is installed system-wide or registered with Windows Installer.
- **Host script shell without MSYS2**: FFmpeg's `configure` and a handful of autotools packages are POSIX `sh` scripts, so a clean, isolated `sh`/`make`/`sed`/`autoconf` runtime (Git for Windows' `usr/bin` plus a handful of MSYS shell-only `.pkg.tar.zst` packages unpacked into a private folder) is staged solely for running shell scripts. It contains **no mingw compiler, no mingw headers, no MSYS/mingw libraries** and is never linked into anything. All C/C++/ASM compiles through `clang` (GNU-style driver targeting `x86_64-pc-windows-msvc`), `llvm-ar` and `lld-link` with `-fms-runtime-lib=static` (`/MT`).
- **Windows-only dependencies**: learned from `FFmpeg-Builds-SVT-AV1-Tritium`, keeping what Windows builds link and omitting Linux/X11 infrastructure:
  - **Included**: SVT-AV1-Tritium (with the fork's FFmpeg `libsvtav1` fractional CRF / preset `-4` / YUV444 / `LENGTH=` Y4M patches), dav1d, libaom (+ VMAF), libvpx, x264, x265 (8/10/12-bit merged), rav1e, VVenC, Kvazaar, davs2, xavs2, uavs3d, LCEVCdec, libopus, libvorbis, libtheora, LAME (`libmp3lame`), TwoLAME, OpenCore AMR, libopenmpt, game-music-emu, libass (+ FreeType/HarfBuzz/Fontconfig/FRIBIDI/libunibreak, DirectWrite enabled), libaribb24, libaribcaption, libbluray (+ libudfread), DVD-Read / DVD-Nav / libdvdcss, libxml2, xz (`--enable-lzma`), zlib, iconv, OpenSSL, Schannel (`--enable-schannel` native TLS), SRT, libssh, librist (+ mbedTLS), libcurl (with nghttp2/nghttp3/ngtcp2/libpsl on FFmpeg 9.1+/master), libjxl, libwebp/libzimg/libsoxr/libsamplerate/rubberband (without libsndfile)/FFTW3, chromaprint, libvidstab, snappy, libzmq, frei0r, LV2/lilv chain, SDL2 (`ffplay`), OpenAL, OpenAPV, OpenCL (headers + static ICD loader), Vulkan (Vulkan-Headers + BtbN static shim loader + shaderc/glslc + libplacebo D3D11/Vulkan), AMF, AviSynth headers, VapourSynth headers, `nv-codec-headers` (`ffnvcodec`, NVENC, NVDEC, CUVID) and Intel `libvpl` (QSV).
  - **Excluded** (Linux/Unix-only, pthread-only or disabled in Tritium's Windows build): X11 / XCB / libX* / libxshmfence / xorg-macros, PulseAudio, libdrm, libpciaccess, VAAPI-on-DRM, whisper.cpp (disabled in Tritium via unconditional `return -1`), `zvbi` (its configure script hard-requires POSIX pthreads and offers no `--without-pthread` option), mingw-w64 CRT/headers/pthreads and mingw-std-threads. `fdk-aac` is built for `nonfree` variants with `--enable-nonfree`.
- **Build script inspired by xav's `build.ps1`**:
  - `.part` staging directories atomically renamed into place for all toolchains.
  - Auto-detected newest versions (LLVM release pages handle point releases missing x86_64 assets; fallbacks walk recent tags).
  - Clean environment (`PATH` contains only our staged tools, MSVC host tools needed for `nmake`, Git's `cmd` and `System32`).
  - Parallel out-of-process dependency builds (`Start-Process pwsh` job slots with a dependency-DAG scheduler, analogous to xav's `bg` / `wait_n` worker pool) while preserving dependency order.
  - `sed`-style anchored replacements with drift detection (`sedx` throws if an anchor moved).
  - Post-build verification that `ffmpeg.exe` imports only Windows system DLLs (`KERNEL32.dll`, `WS2_32.dll`, `d3d11.dll`, etc.) — zero `libgcc`, `libstdc++-6`, `libwinpthread`, MSYS, or `vcruntime140.dll` dependencies — plus real encode/decode smoke tests (FFV1, AAC, SVT-AV1, rav1e, x264, x265).

## Variants & Scheduling

`.github/workflows/build.yml`:

| Trigger | Matrix |
|---|---|
| Push / Pull request | `gpl` (master), `lgpl` (master) |
| Schedule (daily at 04:37 UTC) | `gpl`, `gpl-shared`, `lgpl`, `lgpl-shared` on `master`, plus `gpl` and `gpl-shared` on `release/9.1` and `gpl` on `release/8.1` |
| Manual (`workflow_dispatch`) | Any variant (`gpl`, `gpl-shared`, `lgpl`, `lgpl-shared`, `nonfree`, `nonfree-shared`) and branch/tag (`master`, `release/9.1`, `n9.1`, etc.), with `release` boolean toggle |

Every successful run uploads workflow artifacts, and scheduled / tag / opted-in manual runs create a GitHub Release containing:
- `.7z` static or shared packages per variant and FFmpeg branch (locally falls back to `.zip` when 7-Zip is not installed; on `windows-latest` 7-Zip is preinstalled)
- `checksums.sha256`
- `*.manifest.json` (exact pinned commits of all ~90 dependencies, FFmpeg commit, and clang version used)

In `*-shared` variants FFmpeg itself is built as DLLs (`--enable-shared --disable-static`, with import libraries and headers included in the archive), while the ~90 third-party dependencies remain statically linked into `avcodec.dll`/`avformat.dll`/`avfilter.dll` (x64 COFF is position-independent by default).

`.github/workflows/update-svt-av1-tritium.yml` checks `Uranite/svt-av1-tritium` `main` daily, updates the commit pin in `build/deps.psd1`, validates it compiles natively on Windows, commits the bump, and dispatches the build workflow.

## Running Locally on Windows

Prerequisites: PowerShell 7.4+ (`winget install Microsoft.PowerShell` or the script bootstraps it), Git for Windows (only for `git` and a clean base `usr/bin` of POSIX text tools), and network access. **Visual Studio is not required** (MSVC headers/libs and `nmake.exe` are unpacked from Microsoft's official packages; pass `--sys-msvc` if you prefer your local VS installation).

```powershell
pwsh -NoProfile -ExecutionPolicy Bypass -File build\build.ps1 --variant gpl --branch master --root C:\wf
```

Useful flags:

| Flag | Meaning |
|---|---|
| `--variant <name>` | `gpl` (default), `gpl-shared`, `lgpl`, `lgpl-shared`, `nonfree`, `nonfree-shared` |
| `--branch <ref>` | `master` (default), `release/9.1`, `release/8.1`, tag like `n9.1` |
| `--root <dir>` | Workspace root (must have no spaces; default `C:/wf`) |
| `--only a,b,c` | Build only the listed DAG dependencies (plus their transitive dependencies) |
| `--skip a,b` | Skip specific dependencies in the default selection |
| `--jobs N` | Number of concurrent dependency processes (default: auto from CPU count) |
| `--inner N` | Parallel compile jobs per dependency process (`make -jN` / `ninja -jN`) |
| `--clean` | Wipe `prefix`, `state`, and `stage` under `--root` before building |
| `--lto` | Enable full LTO (`-flto=full`, `--enable-lto=full`) |
| `--deps-only` | Build and install dependencies into `<root>/prefix` without building FFmpeg |
| `--keep-going` | Continue building independent DAG branches when a dependency fails, and report all failures at the end |
| `--ffmpeg-only` | Skip dependency DAG and build/package FFmpeg against whatever libraries are already in `<root>/prefix` |
| `--sys-msvc` | Use the local Visual Studio + Windows SDK installation instead of unpacking Microsoft's packages |
| `--pkg-format zip\|7z` | Archive format (default `7z`; falls back to `zip` if 7-Zip is absent) |
| `--update` | Re-fetch newer toolchains and refresh git trees |

Example — build just a subset of libraries into `C:\wf\prefix`:

```powershell
pwsh -File build\build.ps1 --only zlib,dav1d,libopus,svtav1 --deps-only
```

Manually updating the SVT-AV1-Tritium pin:

```powershell
./util/update-svtav1.ps1 -Ref main -DryRun
./util/update-svtav1.ps1 -Ref main -Commit -Push
```

## Dependency Upstream Pins & Patches

Pins live in `build/deps.psd1` and are taken directly from `FFmpeg-Builds-SVT-AV1-Tritium`'s `scripts.d` files. Patches from that repository are carried in `patches/`:

- `patches/ffmpeg/<branch>.patch` — SVT-AV1-Tritium wrapper improvements and Y4M `LENGTH=` support.
- `patches/aom/*.patch` — built-in VMAF model fallback when `CONFIG_TUNE_VMAF=1`.
- `patches/aribb24/*.patch` — default macro bytes, flush `control_time` reset, DRCS parser fixes.

See [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) for details on how MSVC/UCRT linking is achieved without MinGW.

## Licensing

This repository's scripts are MIT licensed (see `LICENSE`). FFmpeg and the third-party libraries it links are governed by their respective licenses:

- `gpl` builds: GPLv2+/GPLv3 (as configured with `--enable-gpl --enable-version3`).
- `lgpl` builds: LGPLv2.1+/LGPLv3.
- `nonfree` builds: include non-redistributable libraries (`libfdk-aac`) and are marked nonfree by FFmpeg's configure.
