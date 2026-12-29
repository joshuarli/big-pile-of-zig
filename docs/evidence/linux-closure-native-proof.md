# Linux closure: exact integrated native proof

Source `47148b52fcd4c4e34150871bdd57378ce55ea3cf`, tree `b55e8c6a1d47c12d2fe6daa83503dd54bc0b107d`; inert focused workflow driver `f4c9262db93dd1ba797ebfe56e0a10d38d814fd3`. [Run 52537021661](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52537021661) completed all three jobs successfully. This is the actual integrated source, not a substitute build or a qualification claim about a different commit.

## Independent artifact verification

The following actual archives were downloaded independently; exact ZIP lengths and full SHA-256 matched the recorded artifact identities, all member names were unique and all member CRCs verified. Peer script and crypto fixture source hashes additionally matched the source tree bytes.

| Job | Artifact ID | ZIP bytes | ZIP SHA-256 |
| --- | ---: | ---: | --- |
| [sparse and peers](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52537021661/job/162544793106) | 18151457286 | 5751 | 4e10449debc9107258e55a436e30852e8bee018b32f551a90c51d9a2f0c2fbb0 |
| [native amd64](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52537021661/job/162544792508) | 18150378738 | 4493417 | 0fd3498fc739e755868085c834febe3b12f24a601d807789e9a45952f32e5aba |
| [native arm64](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52537021661/job/162544793458) | 18150569072 | 4462577 | 5c210ad1698434c5a9fc450bc1c5bd43de1c96b94405b4458e3f11283cdfe476 |

### BPOZ-317: native Linux sparse observation

Actual Zig 0.17.1 ReleaseSafe x86_64-linux-musl test-unit and test-xsh-contract (rootfs): status 0, 18/18 steps, 61/61 tests; the new named registry case logged the source hole at `4096..4190208` and **passed**. The original Darwin sparse fixture remained explicitly `skipped-target`; no claim of native ARM sparse or fresh macOS qualification. The ordinary rootfs tests ran and the log records both kernel-copy and buffered-copy counters. No physical block-device writes.

### BPOZ-337: real peer key admission and rekey

Pinned XSH `09482c73153eccec520994b47082c0489a7b83e7` generated the fixture host keys. Raw metadata reports UID 1001 and mode 0600 for both ordinary and special rekey host keys and their public files. The existing authenticated client was admitted, wrong public key refused, server offered only publickey (no password method). Nine distinct original peer case names match the preserved expected inventory: OpenSSH handshake/host-key refusal/exec/cancel, Dropbear handshake/host-key refusal/exec, malformed KEXINIT refusal all passed; Dropbear immediate cancellation remains the one explicitly documented skip (peer ignored one TERM and bounded close). Peer exit 0, **8 passed, 1 skipped, 0 failed**. Native rekey exit 0, **4 passed, 0 failed**: OpenSSH client and peer, Dropbear client and short-limit server. Cancellation is not qualified and remains the proposed separately scoped follow-up, not a closure assertion.

Qualification OCI image SHA `61dc9a578997fdf35d5ece06cc73a49e9757a842c9ac096a250cce2760ef30ba`, OpenSSH image SHA `09f8ace9db2f31756ee452de8598f752a2b1bcd0e8617fc86bb2550d8894588d`, Dropbear SHA `5d8647bc53c7049c9766062340e1b0cff4d4f1ec56d490a48864b1e61ebb6248`, rekey image SHA `731f5ca39ddcf09fd8ac4277dea4580975b96176608385d966fdab3512e2006c` (amd64). Raw source manifest eight exact file digests verified.

### BPOZ-11: native functional proof only

Both independently native architectures used exact source and pinned Zig 0.17.1 with the native musl target and existing Rust oracle. The archived Zig primitive products were independently parsed as ELF64 little-endian, machine 62 (AMD64) and 183 (ARM64), with no PT_INTERP, full executable hashes matching the recorded manifest. Recorded Rust oracle hashes are listed separately (oracle executable itself was not included in these ZIPs).

| Artifact | AMD64 SHA-256 | ARM64 SHA-256 |
| --- | --- | --- |
| Zig primitive product (verified) | c5a76f9cce2d948e333ddc219a57fab4074ec31c0d2c84b4edd3256e794b6386 | 7c53eedf7774dc5fea9ae0358326f6d446a7a4b06e99d153baeacd1ba7925ede |
| Rust oracle (recorded) | 9deb2db4e7326c576e1a2c015f2e89b373a429152f4f97751aada804421fa4b9 | 57ee8f2ae8355d397305c7aa510d0deffa6423de8400043443395a7c074db39a |

For each architecture, comparator self-test 5/5 and two HKDF boundary tests pass. Independently rechecked all 5,036 actual raw vector rows, strictly sequential IDs, all 4,742 passes and exactly 294 declared skips with their original reasons, no failures. Differential protocol has exactly 3,611 nonempty case rows; each native and oracle output has strict sequential IDs and a single canonical lower-case whole-byte hex/accept/reject/empty value; **all 3,611 native outputs equal the oracle byte for byte**. All five input/output files are also byte-identical across the two actual native architectures:

| Raw file | SHA-256 |
| --- | --- |
| differential.txt | 75a95c25dd56a42ce5d98e93ab42b21a609bd647fbbe5c8b3e8730a06d15497c |
| native-results.txt and graviola-results.txt | 4c590475eb9f4feb29434f8d8d7d74140bfc1b4b539314b4626fd857c558db4c |
| vectors.txt | a31d31a524ca6687dd9dd99e550b06c70c98312a0397f5e238eb84188a9b8c83 |
| vector-results.txt | 1a13adda9c2995f53d75cf01f2d7b1a4ec871f73c47fad675d5ecbe926afc52d |

This receipt supersedes no timing hold: no TLS, timing, quiet-host statistical qualification, production provider promotion, or independent security audit was run. Production approval remains held. The evidence-only child commit changes none of the tested functional source, TODO, owner decisions, or canonical pin.
