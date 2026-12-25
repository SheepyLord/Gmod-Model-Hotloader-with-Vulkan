# native/hands/lzma

The LZMA decoder from Igor Pavlov's LZMA SDK. [`../map.cpp`](../map.cpp) uses it to inflate the
LZMA-compressed lumps of a Source map (`LzmaDecode`, one call per lump). Decoder only; nothing here can
compress.

| | |
|---|---|
| Source | The RTX Remix loader repository's `third_party/lzma`, itself <https://github.com/ip7z/7zip>, tag `26.05`, folder `C/` |
| Licence | Public domain, stated in every source file's header ("Igor Pavlov : Public domain"); see [LICENSE](LICENSE) |
| Changes | None. The files are byte-identical to the RTX repository's `third_party/lzma` copy (and so to the tag) |

| File | SHA-256 |
|---|---|
| `LzmaDec.c` | `4E6EC665A6DF01F1722E2B2FC36DC5E3AA7C3890E0F8CB11C6A07C9A01F3309B` |
| `LzmaDec.h` | `3AAF07B4AE4173A2D103179455DC7089B5DDBC7FC3DB3C0E40964A7499C69266` |
| `7zTypes.h` | `A5D03B8CB65CD3A2A56BDE46DD68FB356D2EBACD9D70283E7D4D20B4E0A64713` |
| `Precomp.h` | `C8903F2E36A771A272D8981E1E9FFED5BA16CA3D2F3DCA6D1414D2340A6829D0` |
| `Compiler.h` | `D5E42BE77D26BEAA8C81D3E62EF99FC5685736CFC079779FDB9154D05FA8BC4A` |
| `LICENSE` | `0484146E4731388DAD1A13C07B50ED9A3DB509F133C6110002445728C9E56B3F` |

These five source files are the decoder's whole include closure (`LzmaDec.c` -> `Precomp.h` ->
`Compiler.h`; `LzmaDec.h` -> `7zTypes.h`); no platform header is pulled in, and the same files build on
Windows and Linux. `map.cpp` includes `lzma/LzmaDec.h` relative to its own folder, so no include
directory is needed.

## Build

`LzmaDec.c` is compiled as C into its own static library, linked privately into the runtime, so its
symbols are not among the runtime's exported ones (`WINDOWS_EXPORT_ALL_SYMBOLS` exports only the
target's own objects) and third-party code keeps its own warning level (no `/W4`, no `/WX`).

## Updating

Take the files from the RTX repository's `third_party/lzma` after it is updated (its README names the tag and
the hashes), copy them here unchanged and update the table above.
