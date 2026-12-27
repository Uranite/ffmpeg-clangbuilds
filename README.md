# ffmpeg-clangbuilds

Native Windows x64 builds of FFmpeg compiled with Clang on Windows, rather than cross-compiled from Linux or built with MinGW.

Clang delivers faster video encoding and decoding performance than GCC, and targeting native Windows is faster than Clang targeting MinGW. Threading uses native Win32 calls (`w32threads`) instead of going through the `winpthreads` POSIX emulation layer, and binaries link the Microsoft C/C++ runtime statically (`/MT`) instead of MinGW's CRT and `libstdc++`.

## Releases & Variants

Automated builds run weekly on Sundays on GitHub Actions and publish to GitHub Releases, with extra builds whenever SVT-AV1-Tritium is updated.

| Variant | License | Notes |
|---|---|---|
| `gpl` | GPLv2+ / GPLv3 | Static executables (`ffmpeg`, `ffprobe`, `ffplay`) |
| `gpl-shared` | GPLv2+ / GPLv3 | FFmpeg built as DLLs with headers and import libs |
| `lgpl` | LGPLv2.1+ / LGPLv3 | Static executables without GPL-only libraries |
| `lgpl-shared` | LGPLv2.1+ / LGPLv3 | Shared FFmpeg DLLs without GPL-only libraries |
| `nonfree` / `nonfree-shared` | Non-redistributable | Adds `libfdk-aac` (`--enable-nonfree`) |

Weekly GitHub Releases build FFmpeg `master` only and publish the `gpl` variant. Other variants (`gpl-shared`, `lgpl`, `lgpl-shared`, `nonfree`, `nonfree-shared`) can be built via **Run workflow** in the Actions tab. Each release includes `.7z` archives, `checksums.sha256`, and a `*.manifest.json` recording the exact FFmpeg, dependency, and Clang versions used.

## Included Libraries

Builds include roughly 90 Windows-compatible libraries, notably:

- **Video:** SVT-AV1-Tritium, dav1d, libaom, x264, x265 (8/10/12-bit), rav1e, libvpx, VVenC, Kvazaar
- **Hardware Acceleration:** NVENC / NVDEC / CUVID, Intel QSV (`libvpl`), AMD AMF, Vulkan (`libplacebo`, `shaderc`), D3D11, OpenCL
- **Audio, Subtitles & Media:** Opus, Vorbis, LAME, libass (with DirectWrite), libjxl, libwebp, libbluray, DVD support, Schannel/OpenSSL, SRT, SDL2 (`ffplay`), AviSynth and VapourSynth headers

See `build/deps.psd1` for the complete list of pinned dependencies, and `patches/` for applied patches.

## Building Locally

**Requirements:** Windows 10/11 x64. PowerShell 7.4+ and Git for Windows are auto-installed if missing. Visual Studio is not needed; compilers and libraries are downloaded locally into `.build/`.

```powershell
./build/build.ps1 --variant gpl --branch master
```

Archives (`.7z`, plus `*.manifest.json` and `checksums.sha256`) are written to `.build/artifacts/`.

### Common Options

| Flag | Description |
|---|---|
| `--variant <name>` | `gpl` (default), `gpl-shared`, `lgpl`, `lgpl-shared`, `nonfree`, `nonfree-shared` |
| `--branch <ref>` | Git branch or tag to build (default: `master`) |
| `--no-native` | Build for generic x86-64 instead of `-march=native` |
| `--root <dir>` | Workspace directory override without spaces (default: `.build/` inside the repository) |
| `--jobs N` / `--inner N` | Concurrent dependency builds / per-build compile threads |
| `--enable a,b` / `--disable a,b` | Enable opt-in libraries (`whisper`, `frei0r`, etc.) or turn off specific libraries (and anything depending on them) |
| `--deps-only` / `--ffmpeg-only` | Build only dependencies, or build FFmpeg against an existing prefix |
| `--clean` | Remove previous build state and staged outputs before starting |

Example: build only dav1d and SVT-AV1 and compile FFmpeg with just those external libraries enabled:

```powershell
./build/build.ps1 --only dav1d,svtav1
```

## Architecture

The build uses LLVM's `clang`, `lld-link`, and binutils with a minimal isolated POSIX shell environment strictly for running `configure` scripts. Nothing is installed system-wide. For details on toolchain staging, MSVC/UCRT linking, and verification checks, see [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md).

## Building LLVM with PGO

`.github/workflows/build-llvm-pgo.yml` builds a PGO-optimized LLVM release with IR profile-guided optimization against the MSVC static CRT (`/MT`).

It checks weekly (Mondays at 03:23 UTC) for a new LLVM release and rebuilds only when LLVM is updated. Rebuilds run an IR PGO pipeline via `build/build-llvm-pgo.ps1`:
1. Uses stage-0 `clang` directly when it already matches the target LLVM version (or bootstraps a stage-1 `clang` + `lld` from source if needed).
2. Builds an instrumented (`-fprofile-generate`) `clang` + `lld`, then trains it on a native FFmpeg + core codecs/libraries build in an isolated training root to collect `.profraw` profiles, merged with `llvm-profdata`.
3. Rebuilds LLVM with `LLVM_PROFDATA_FILE` pointing to that merged profile and packages the result as `.7z`.

To force an immediate rebuild or manual publish, trigger **Build PGO LLVM Toolchain** from the Actions tab (`force` to rebuild without waiting for a change). Published releases are tagged `llvm-pgo-<version>` with a floating `llvm-pgo-latest` release. The FFmpeg build workflow automatically uses `llvm-pgo-latest` when available (falling back to official LLVM otherwise); to use it locally, extract the archive and pass `--llvm <extracted-folder>` to `build.ps1`.

## Acknowledgments

- [`xav`](https://github.com/emrakyz/xav), a great source of inspiration for the native Windows PowerShell build script architecture.

## License

The build scripts in this repository are MIT licensed (see [LICENSE](LICENSE)). Compiled binaries are subject to the licenses of FFmpeg and their linked libraries (`gpl`, `lgpl`, or `nonfree` depending on the variant).
