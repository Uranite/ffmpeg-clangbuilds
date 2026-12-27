# ffmpeg-llvm

Native Windows x64 builds of FFmpeg compiled with LLVM/Clang against the Microsoft MSVC CRT and Windows SDK, built natively on Windows rather than cross-compiled from Linux.

Binaries link the MSVC C/C++ runtime statically (`/MT`) instead of MinGW's CRT, libstdc++, or winpthreads.

## Releases & Variants

Automated builds run daily on GitHub Actions and publish to GitHub Releases.

| Variant | License | Notes |
|---|---|---|
| `gpl` | GPLv2+ / GPLv3 | Static executables (`ffmpeg`, `ffprobe`, `ffplay`) |
| `gpl-shared` | GPLv2+ / GPLv3 | FFmpeg built as DLLs with headers and import libs |
| `lgpl` | LGPLv2.1+ / LGPLv3 | Static executables without GPL-only libraries |
| `lgpl-shared` | LGPLv2.1+ / LGPLv3 | Shared FFmpeg DLLs without GPL-only libraries |
| `nonfree` / `nonfree-shared` | Non-redistributable | Adds `libfdk-aac` (manual build only) |

Daily GitHub Releases build FFmpeg `master` only (`gpl`, `gpl-shared`, `lgpl`, and `lgpl-shared`). Each release includes `.7z` archives, `checksums.sha256`, and a `*.manifest.json` recording the exact FFmpeg, dependency, and Clang versions used.

In `*-shared` builds, third-party libraries remain statically linked into the FFmpeg DLLs.

## Included Libraries

Builds include roughly 90 Windows-compatible libraries, notably:

- **Video:** SVT-AV1-Tritium (with fractional CRF, preset `-4`, YUV444, and Y4M `LENGTH=` patches), dav1d, libaom (+ VMAF), x264, x265 (8/10/12-bit), rav1e, libvpx, VVenC, Kvazaar
- **Hardware Acceleration:** NVENC / NVDEC / CUVID, Intel QSV (`libvpl`), AMD AMF, Vulkan (`libplacebo`, `shaderc`), D3D11, OpenCL
- **Audio, Subtitles & Media:** Opus, Vorbis, LAME, libass (with DirectWrite), libjxl, libwebp, libbluray, DVD support, Schannel/OpenSSL, SRT, SDL2 (`ffplay`), AviSynth and VapourSynth headers

See `build/deps.psd1` or a release's `*.manifest.json` for the complete list of pinned dependencies, and `patches/` for applied patches.

## Building Locally

**Requirements:** PowerShell 7.4+ and Git for Windows. Visual Studio does not need to be installed: the build script fetches official LLVM releases alongside MSVC and Windows SDK packages into an isolated workspace inside the repository folder (all build and staging directories are gitignored). Nothing is installed system-wide.

```powershell
pwsh -NoProfile -ExecutionPolicy Bypass -File build\build.ps1 --variant gpl --branch master
```

Archives (`.7z` by default, plus `*.manifest.json` and `checksums.sha256`) are written to `artifacts/` inside the repository.

### Common Options

| Flag | Description |
|---|---|
| `--variant <name>` | `gpl` (default), `gpl-shared`, `lgpl`, `lgpl-shared`, `nonfree`, `nonfree-shared` |
| `--branch <ref>` | Git branch or tag to build (default: `master`) |
| `--root <dir>` | Workspace directory override without spaces (default: the repository folder itself) |
| `--sys-msvc` | Use an existing local Visual Studio + Windows SDK installation |
| `--sys-deps` | Use system-installed tools where available (7-Zip `7z.exe` from PATH/Program Files for packaging, failing if not installed). By default the script is self-contained and downloads standalone `7zr.exe` into `opt/tools-bin/` |
| `--lto` | Enable full link-time optimization |
| `--jobs N` / `--inner N` | Concurrent dependency builds / per-build compile threads |
| `--enable a,b` / `--disable a,b` | Enable opt-in libraries (`whisper`, `frei0r`, etc.) or turn off specific libraries (and anything depending on them). `frei0r` (GPL variants) bundles its plugin DLLs under `bin/frei0r-1/` when enabled |
| `--deps-only` / `--ffmpeg-only` | Build only dependencies, or build FFmpeg against an existing prefix |
| `--clean` | Remove previous build state and staged outputs before starting |

Example: build a small subset of dependencies into `prefix/` inside the repository:

```powershell
pwsh -File build\build.ps1 --only zlib,dav1d,opus,svtav1 --deps-only
```

## Architecture

The build uses LLVM's `clang`, `lld-link`, and binutils with a minimal isolated POSIX shell environment strictly for running `configure` scripts. Nothing is installed system-wide. For details on toolchain staging, MSVC/UCRT linking, and verification checks, see [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md).

## Building LLVM with PGO

`.github/workflows/build-llvm-pgo.yml` builds a PGO-optimized LLVM release (`clang`, `clang++`, `lld-link`, and binutils) with IR profile-guided optimization against the MSVC static CRT (`/MT`).

It checks daily for a new latest LLVM release (or a change in dependency pins/build scripts) and only rebuilds when either changes. Rebuilds run a 3-stage native PGO pipeline via `build/build-llvm-pgo.ps1` (using the same staged stage-0 compiler, MSVC CRT, and Windows SDK packages as the main builds):
1. Builds a release `clang` + `lld` from LLVM source.
2. Builds an instrumented (`-fprofile-generate`) `clang` with stage 1, then compiles real dependency libraries from this project (`zlib`, `brotli`, `opus`, `dav1d`, `vorbis`, `theora`, `libpng`, and more) using that instrumented compiler in an isolated training root to collect `.profraw` profiles, merged with `llvm-profdata`.
3. Rebuilds LLVM with `LLVM_PROFDATA_FILE` pointing to that merged profile and packages the result as `.7z`.

To force an immediate rebuild or manual publish, trigger **Build PGO LLVM Toolchain** from the Actions tab (`force` to rebuild without waiting for a change). Published releases are tagged `llvm-pgo-<version>` with a floating `llvm-pgo-latest` release. To build FFmpeg with a PGO compiler produced by this workflow, extract its archive and pass `--llvm <extracted-folder>` to `build.ps1`.

## Acknowledgments

- [`xav`](https://github.com/emrakyz/xav), a great source of inspiration for the native Windows PowerShell build script architecture.

## License

The build scripts in this repository are MIT licensed (see `LICENSE`). Compiled binaries are subject to the licenses of FFmpeg and their linked libraries (`gpl`, `lgpl`, or `nonfree` depending on the variant).
