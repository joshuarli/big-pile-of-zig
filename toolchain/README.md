# Bundled Zig 0.17.1 toolchain

Official Zig Software Foundation release archives for macOS aarch64, Linux x86_64, and Linux aarch64. Use `./zig` at the repo root as the launcher.

| Origin URL (under `https://ziglang.org/download/0.17.1/`) | sha256 | Bytes | Signature |
| --- | --- | --- | --- |
| `zig-aarch64-macos-0.17.1.tar.xz` | `75f1bc7a1e9852f17ec9a0c1895f767c4ec56d46bc8a834920eece1d0359dd8d` | 54001240 | `zig-aarch64-macos-0.17.1.tar.xz.minisig` |
| `zig-x86_64-linux-0.17.1.tar.xz` | `3581863e3cbcfd0fce0efc682ce7e9e93da96668a977791d356a26d2a7e9b17a` | 57411036 | `zig-x86_64-linux-0.17.1.tar.xz.minisig` |
| `zig-aarch64-linux-0.17.1.tar.xz` | `a1546d5646eb184437918d6635ca6b762a0e889eac09cef720ee7a1ed3fe7795` | 52977364 | `zig-aarch64-linux-0.17.1.tar.xz.minisig` |

Signing key: `zig.minisign.pub`, Zig Software Foundation release key `RWSGOq2NVecA2UPNdBUZykf1CCb147pkmdtYxgb3Ti+JO/wCYvhbAb/U` (key id `863aad8d55e700d9`), published on https://ziglang.org/download/. Official signatures use `.minisig`, not `.sig`.

License: MIT (`LICENSE` at the root of each archive); reference https://codeberg.org/ziglang/zig/src/tag/0.17.1/LICENSE. `manifest.json` is the machine-readable record; `SHA256SUMS` is the checked-in hash list used by `./zig`. See `docs/toolchain.md` for the host baseline and offline verification.
