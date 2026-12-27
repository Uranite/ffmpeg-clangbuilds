@{
    Ffmpeg        = @{ Repo = 'https://github.com/FFmpeg/FFmpeg.git' }

    zlib          = @{ Repo = 'https://github.com/madler/zlib.git'; Commit = '99623ef7097352da7993ba614161fd6a311e046e' }
    iconv         = @{ Url = 'https://ftp.gnu.org/pub/gnu/libiconv/libiconv-1.19.1.tar.gz'; Strip = 'libiconv-1.19.1' }
    brotli        = @{ Repo = 'https://github.com/google/brotli.git'; Commit = '3dce8720b74194027c7b4cf42dee5bd159786df5' }
    zstd          = @{ Repo = 'https://github.com/facebook/zstd.git'; Commit = 'de6359d7ea2949afa1407ed2fc2423777ebf1e23' }
    xxhash        = @{ Repo = 'https://github.com/Cyan4973/xxHash.git'; Commit = '2ec67caeb18ec15ae60c0853174331089acddfc0' }
    xz            = @{ Repo = 'https://github.com/tukaani-project/xz.git'; Commit = 'f54febc540607b3bdee0a0e6793355df2a7e9f61' }
    libpng        = @{ Repo = 'https://github.com/pnggroup/libpng.git'; Commit = '5408ee7a2e56555cc4b0acc4051ae241fee38cf3' }
    libwebp       = @{ Repo = 'https://chromium.googlesource.com/webm/libwebp'; Commit = '67b8354c37d21f36d6d5cdd027ca0bcf94d3243d' }
    openssl       = @{ Url = 'https://github.com/openssl/openssl/releases/download/openssl-3.6.5/openssl-3.6.5.tar.gz'; Strip = 'openssl-3.6.5' }

    ogg           = @{ Repo = 'https://github.com/xiph/ogg.git'; Commit = '06a5e0262cdc28aa4ae6797627a783b5010440f0' }
    opus          = @{ Repo = 'https://github.com/xiph/opus.git'; Commit = 'f1afc4222aff7c5456d27581ec618ae64158fbe1' }
    vorbis        = @{ Repo = 'https://github.com/xiph/vorbis.git'; Commit = '1b75110b5a2754ba1931d82dd83cb822b266a21d' }
    theora        = @{ Repo = 'https://github.com/xiph/theora.git'; Commit = '28fd5ec77f0ad0e07a371cef1047828116f6bd8a' }

    fribidi       = @{ Repo = 'https://github.com/fribidi/fribidi.git'; Commit = '15393e4937aa95bcf865d92143735746aeb654fa' }
    unibreak      = @{ Repo = 'https://github.com/adah1972/libunibreak.git'; Commit = 'ff24f284a567a006c183b3507b6c650d6ec68b94' }
    libxml2       = @{ Repo = 'https://github.com/GNOME/libxml2.git'; Commit = '21c8223ac091b81d5914c52eb20b1b063e29cb92' }

    freetype1     = @{ Repo = 'https://gitlab.freedesktop.org/freetype/freetype.git'; Commit = 'dbb00e529e69a2be629a9ef98498e4f9b188aab1' }
    harfbuzz      = @{ Repo = 'https://github.com/harfbuzz/harfbuzz.git'; Commit = '8f1a4e0634a35182e5dd04401edcf57acf5eb12e' }
    fontconfig    = @{ Repo = 'https://gitlab.freedesktop.org/fontconfig/fontconfig.git'; Commit = 'bb21be622280981392c0335fc22202fbba46d247' }
    freetype      = @{ Repo = 'https://gitlab.freedesktop.org/freetype/freetype.git'; Commit = 'dbb00e529e69a2be629a9ef98498e4f9b188aab1' }
    libass        = @{ Repo = 'https://github.com/libass/libass.git'; Commit = '21b5a54fceff49c126c201d4b51c6445287a5072' }
    aribb24       = @{ Repo = 'https://github.com/nkoriyama/aribb24.git'; Commit = '5e9be272f96e00f15a2f3c5f8ba7e124862aec38' }
    aribcaption   = @{ Repo = 'https://github.com/xqq/libaribcaption.git'; Commit = 'd59c9d6403645dd7e8098b02b887a6723b15259b' }

    dav1d         = @{ Repo = 'https://code.videolan.org/videolan/dav1d.git'; Commit = '6c7bee685677fd997a431302be4fea8ea4017606' }
    vmaf          = @{ Repo = 'https://github.com/Netflix/vmaf.git'; Commit = 'cf677baaa039723876fff8c2677164f25102e684' }
    svtav1        = @{ Repo = 'https://github.com/Uranite/svt-av1-tritium.git'; Commit = '6a8f0d3f588f56e1df3be8ef942370240382cfe9' }
    davs2         = @{ Repo = 'https://github.com/pkuvcl/davs2.git'; Commit = 'b41cf117452e2d73d827f02d3e30aa20f1c721ac' }
    xavs2         = @{ Repo = 'https://github.com/pkuvcl/xavs2.git'; Commit = 'eae1e8b9d12468059bdd7dee893508e470fa83d8' }
    uavs3d        = @{ Repo = 'https://github.com/uavs3/uavs3d.git'; Commit = '0e20d2c291853f196c68922a264bcd8471d75b68' }
    lcevcdec      = @{ Repo = 'https://github.com/v-novaltd/LCEVCdec.git'; Commit = 'e295d8438ba554bc541fb269baa9cbd567b626a8' }

    x264          = @{ Repo = 'https://code.videolan.org/videolan/x264.git'; Commit = '0480cb05fa188d37ae87e8f4fd8f1aea3711f7ee' }
    x265          = @{ Repo = 'https://github.com/Multicorewareinc/x265.git'; Commit = '217c4f9b88a06513afb7ea44d55b832d6618f80c' }
    libvpx        = @{ Repo = 'https://chromium.googlesource.com/webm/libvpx'; Commit = '7e000a41a7727d5b9477dbbe5727431560d6a16c' }
    aom           = @{ Repo = 'https://aomedia.googlesource.com/aom'; Commit = 'aac27b8f291ed449fac576bcce0ad0ca189be851' }
    rav1e         = @{ Repo = 'https://github.com/xiph/rav1e.git'; Commit = '31435de9d76fddd38f6dcc31d4014574cebb2092' }
    vvenc         = @{ Repo = 'https://github.com/fraunhoferhhi/vvenc.git'; Commit = '7804c92e133983e5d81c88d0ae642201d73ee457' }
    kvazaar       = @{ Repo = 'https://github.com/ultravideo/kvazaar.git'; Commit = '96aa3ed05a9a86b422d307b8618c91d12919bc73' }

    mp3lame       = @{ Url = 'https://downloads.sourceforge.net/project/lame/lame/3.100/lame-3.100.tar.gz'; Strip = 'lame-3.100' }
    twolame       = @{ Repo = 'https://github.com/njh/twolame.git'; Commit = '6fced852d4d5cfad58cf9dbe3ea619b08e87d398' }
    'fdk-aac'     = @{ Repo = 'https://github.com/mstorsjo/fdk-aac.git'; Commit = 'ec82feb39662ac77e24ee9b324d5962e91bc79c5' }
    zvbi          = @{ Repo = 'https://github.com/zapping-vbi/zvbi.git'; Commit = '34bb6f660c5c1bacd4a66cc7b22311e4ca3c1ab5' }
    'opencore-amr'= @{ Repo = 'https://git.code.sf.net/p/opencore-amr/code'; Commit = '7dba8c32238418ce0b316a852b2224df586ca896' }
    openmpt       = @{ Url = 'https://lib.openmpt.org/files/libopenmpt/src/libopenmpt-0.8.11+release.autotools.tar.gz'; Strip = 'libopenmpt-0.8.11' }
    gme           = @{ Repo = 'https://github.com/libgme/game-music-emu.git'; Commit = '8238afd9503a59ffcec0e2685584d5ce819ad7c6' }
    snappy        = @{ Repo = 'https://github.com/google/snappy.git'; Commit = '946606459314e55d029c85f9a8c46f8809467f0f' }
    soxr          = @{ Repo = 'https://git.code.sf.net/p/soxr/code'; Commit = '945b592b70470e29f917f4de89b4281fbbd540c0' }
    libsamplerate = @{ Repo = 'https://github.com/libsndfile/libsamplerate.git'; Commit = '0844c208f683527c08ea8a80acc13b398aa9c8bf' }
    fftw3         = @{ Url = 'https://www.fftw.org/fftw-3.3.10.tar.gz'; Strip = 'fftw-3.3.10' }
    rubberband    = @{ Repo = 'https://github.com/breakfastquay/rubberband.git'; Commit = 'e4296ac80b1170018a110bc326fd0d45a0eb27d6' }
    vidstab       = @{ Repo = 'https://github.com/georgmartius/vid.stab.git'; Commit = 'e2445c4081658318223762a696eb1c645c2d7168' }
    chromaprint   = @{ Repo = 'https://github.com/acoustid/chromaprint.git'; Commit = '3b38c100022bdfb49be7797c4828a476f1621d55'; Submodules = @('src/3rdparty/kissfft') }
    zimg          = @{ Repo = 'https://github.com/sekrit-twc/zimg.git'; Commit = '67e0603271c080e22c8429856dd4a8a56587e61e'; Submodules = $true }
    zmq           = @{ Repo = 'https://github.com/zeromq/libzmq.git'; Commit = '46493370217ac135246617fa2f6ac819d8b61bfc' }

    libssh        = @{ Repo = 'https://gitlab.com/libssh/libssh-mirror.git'; Commit = '5138d46fd3b844d525b05938bf55a6d0d924c8d2' }
    srt           = @{ Repo = 'https://github.com/Haivision/srt.git'; Commit = '23af65f7dafb0f65b80312b859f80aeece557924' }
    mbedtls       = @{ Url = 'https://github.com/Mbed-TLS/mbedtls/releases/download/mbedtls-4.3.0/mbedtls-4.3.0.tar.bz2'; Strip = 'mbedtls-4.3.0' }
    librist       = @{ Repo = 'https://code.videolan.org/rist/librist.git'; Commit = 'a911bee8904d88beb1ccd3349ff9a3de1cadc1a6' }

    nghttp2       = @{ Repo = 'https://github.com/nghttp2/nghttp2.git'; Commit = 'c785bf23f9d77966085ae1b32717f3e8c8d12090' }
    nghttp3       = @{ Repo = 'https://github.com/ngtcp2/nghttp3.git'; Commit = 'e06a63ac6a0267149b480cd7fe04c8ea9a366d9e'; Submodules = @('lib/sfparse') }
    ngtcp2        = @{ Repo = 'https://github.com/ngtcp2/ngtcp2.git'; Commit = '9595a0dda7990b95cc2ff728d2524d7db0a8b7f3' }
    libpsl        = @{ Repo = 'https://github.com/rockdaboot/libpsl.git'; Commit = '88331dae18f1824ab033f7e77880cf65814fc21a' }
    lcms2         = @{ Repo = 'https://github.com/mm2/Little-CMS.git'; Commit = 'ed288c301bd85eaabcb9e1ae0f73540c5f129e1e' }
    'psl-list'    = @{ Repo = 'https://github.com/publicsuffix/list.git'; Commit = 'ee4f2faaca9387a7cf3d433e68484b82c9542543'; NoStrip = $true }
    libcurl       = @{ Repo = 'https://github.com/curl/curl.git'; Commit = 'd999cc6c6bb1f73ca60593355e522f97240317ad' }

    libjxl        = @{ Repo = 'https://github.com/libjxl/libjxl.git'; Commit = 'a14f4e0ff32c07cbd19eae144c850e8bbfee2261'; Submodules = @('third_party/highway') }
    opencl        = @{ Headers = 'https://github.com/KhronosGroup/OpenCL-Headers/archive/82f60316cc142e7b21dc1d8983b26de18858fbd9.tar.gz'; Loader = 'https://github.com/KhronosGroup/OpenCL-ICD-Loader/archive/d0be526adb156de7f701024acc811182c984d4c5.tar.gz' }
    whisper       = @{ Repo = 'https://github.com/ggml-org/whisper.cpp.git'; Commit = 'aba02defd6bb6ff5de63721c21e3456645c153e2' }

    'vulkan-headers' = @{ Repo = 'https://github.com/KhronosGroup/Vulkan-Headers.git'; Commit = 'v1.4.368' }
    vulkan        = @{ Url = 'https://github.com/KhronosGroup/Vulkan-Headers/raw/v1.4.368/include/vulkan/vulkan_core.h' }
    'spirv-headers'= @{ Repo = 'https://github.com/KhronosGroup/SPIRV-Headers.git'; Commit = '5c6004e758e0c80185ef2cee93ae5c10fa342a5b' }
    'spirv-cross' = @{ Repo = 'https://github.com/KhronosGroup/SPIRV-Cross.git'; Commit = '57e4efcc84112abcd426dc5ec248b5339bee04f2' }
    shaderc       = @{ Repo = 'https://github.com/google/shaderc.git'; Commit = '05814952134d09f8b54ae925afe578fc341cf6c1' }
    libplacebo    = @{ Repo = 'https://code.videolan.org/videolan/libplacebo.git'; Commit = 'e608e5b799b6515af2689fddbbed66ffae7b724c'; Submodules = $true }

    sdl2          = @{ Repo = 'https://github.com/libsdl-org/SDL.git'; Commit = 'fe30456e94e89ef2cab50172121bffb7f7f50830' }
    openal        = @{ Repo = 'https://github.com/kcat/openal-soft.git'; Commit = '0609c8df5848040a13d67d790ac65ed95fad265f' }
    openapv       = @{ Repo = 'https://github.com/AcademySoftwareFoundation/openapv.git'; Commit = '3f0291391dbb1fbc27229b2543aad4ce778b0d72' }
    openjpeg      = @{ Repo = 'https://github.com/uclouvain/openjpeg.git'; Commit = '8314119b067c0fc77834731168daaebd379fdb12' }
    openh264      = @{ Repo = 'https://github.com/cisco/openh264.git'; Commit = '1bca62311e447fd9c39fc93de2c4b96cd5ce971c' }
    onevpl        = @{ Repo = 'https://github.com/intel/libvpl.git'; Commit = '412c5cffe3022d5ebb8a955c3b30afe7bd2e3929' }
    nvheaders     = @{ Repo = 'https://github.com/FFmpeg/nv-codec-headers.git'; Commit = 'f2053071ea93137255b6dcf42e9b4c9e0965a44e' }
    amf           = @{ Repo = 'https://github.com/GPUOpen-LibrariesAndSDKs/AMF.git'; Commit = '57ee0cfb0e1a08d9041f77435653794c1b012be0'; Sparse = @('amf/public/include') }
    avisynth      = @{ Repo = 'https://github.com/AviSynth/AviSynthPlus.git'; Commit = '5da089a5889a69ebacc25139c7718b4ab12f3cfb' }
    vapoursynth   = @{ Repo = 'https://github.com/vapoursynth/vapoursynth.git'; Commit = 'R82' }

    libudfread    = @{ Repo = 'https://code.videolan.org/videolan/libudfread.git'; Commit = 'b0bc6957e7e07d5f35391f210596d9eb71cffdd9' }
    'dvd-css'     = @{ Repo = 'https://code.videolan.org/videolan/libdvdcss.git'; Commit = '811ce97a1d4d1c9d936f4b2707f533a9ef768251' }
    'dvd-read'    = @{ Repo = 'https://code.videolan.org/videolan/libdvdread.git'; Commit = '0f30df53125b564ef45903714403ce0a1e6c5e9e' }
    'dvd-nav'     = @{ Repo = 'https://code.videolan.org/videolan/libdvdnav.git'; Commit = '8147ccd35e5aae4afdd21171cf7b6b4d8f179d28' }
    libbluray     = @{ Repo = 'https://code.videolan.org/videolan/libbluray.git'; Commit = '4613535451af402c6d72665e8cd88be1b29c9158' }
    libxvid       = @{ Url = 'https://downloads.xvid.com/downloads/xvidcore-1.3.7.tar.gz'; Strip = 'xvidcore' }
    frei0r        = @{ Repo = 'https://github.com/dyne/frei0r.git'; Commit = 'f09dad3aeb8160244febac49589e47a1513549d4' }

    lv2           = @{ Repo = 'https://github.com/lv2/lv2.git'; Commit = '3c57dae600a5ad8d05acd53ee3490f7d91cb7be6' }
    serd          = @{ Repo = 'https://github.com/drobilla/serd.git'; Commit = 'b621b0bc790d1e8102d3138ead16b974ddda8432' }
    zix           = @{ Repo = 'https://github.com/drobilla/zix.git'; Commit = '17d632393f5addb6fa24dda2927b96515407cca7' }
    sord          = @{ Repo = 'https://github.com/drobilla/sord.git'; Commit = '4b5232bb91e7f2f1b84df384494d073fabbcd312' }
    sratom        = @{ Repo = 'https://github.com/lv2/sratom.git'; Commit = '9e8ee84eed502e6030ce8bb49694fd28542b08fc' }
    lilv          = @{ Repo = 'https://github.com/lv2/lilv.git'; Commit = '4b8f30055fa5cb4134a2eb45fc1555bc04289314' }
}
