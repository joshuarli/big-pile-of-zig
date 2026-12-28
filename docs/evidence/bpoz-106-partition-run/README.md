# BPOZ-106 partition fixture execution receipts

Final source branch `codex/bpoz-106-partition-fixture-writer`, commit
bd5dac919c669f695179b294912421770fe33a83 (based on main
1911a0569818fbb7adc463d51d4fdd68dbe983cd); source blob
4206e7eeaab0354e9f3d451611d730236f8d2454,
SHA256 14bd1e5a21cb0756513966a9194e0f482e7f5ec47b342d4bef3602e099ff64cb.
Preformat source 8e605209d3b10eea6b1a360a93b29685498ba0b1 had the same six
passes; format changed only whitespace. Final fmt exit0, actual focused
`./zig test -OReleaseSafe libs/sys/src/linux/partition.zig` exit0, 6/6,
pinned Zig 0.17.1 verified compiler tree digest
aa10ce205950818f20af75b6a34c9b1adeca1e0badb976377a2e37fe0bdde051.
Linux x86_64 ELF64 test executable static, no dynamic section or interpreter,
SHA256 59ad093e20fda3fde3aa9e4b65e16681cbd16f023aee7465cdd3286920b5af50.
Raw Zig log SHA256
2c9e22f6e03ddf3a985306b402c781899e272657f7053333674966bfe6633b7a.

Independent authenticated Rust XSH verification binary source revision
6aa5a740ab1fb218bad6ec161c96edbfda9d99c8, SHA256
3287e6b162d311e256074773ef5e2ba5c9d9f39dbeb1839d8ee1c9f248583e34
as recorded by BPOZ reference.json, executed the three attached XSH scripts
in order against one newly created 131072-byte ordinary temporary regular
file filled with 0xa5. File creation used exclusive create/no-follow and
fstat regular-file check; every invocation re-verified regular-file,
non-symlink and exact same canonical scratch path. Substitute
`@OWNED_REGULAR_FIXTURE@` only with a fresh privately owned ordinary
fixture. Never run these scripts against a device node, loop device,
symlink or live filesystem. The raw outputs are OK, ERR, OK,
and full-image SHA256 values match the independent goldens exactly.
Invalid DOS replacement left all GPT bytes unchanged. Receipt SHA256
c3a34157d818534c5b069c2004210e5df1b8d2288912a154b1c7864f555dc3a5.

Rust regular files use 512-byte logical sectors; the 4096-sector goldens
are independent in-memory controls, not Rust device qualification.
No actual device, loop, privileged write or kernel reread was performed.
Package-wide/native ARM64 and macOS tests remain separate; real device
integration remains open. No hosted test or PR was triggered.
