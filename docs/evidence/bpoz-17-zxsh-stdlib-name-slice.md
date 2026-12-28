# BPOZ-17: independent ZXSH deprecated-name reduction

This source-only slice is based on exact main
`a07d7a84c503e6099de165be6060439abe3bd890`. All 19 base path blobs also match immutable active proof
source a0989daa, and were checked against the current main directory.
No shared semantic evaluator/checker/lowerer, applet, test or proof path
is edited. All 96 changes are pinned Zig 0.17.1 direct standard-library
names/wrappers: find variants preserve direction/start offsets; allocator
print and sentinel wrappers preserve allocation, formatting and sentinel
values; std.mem print wrappers retain exact buffer; std.Io.Dir path
names and std.lang.Endian retain the same aliases. No test expectations,
error policy, rule exemptions, or debt catalog entries change.

| Path | References migrated |
| --- | ---: |
| host_accounts.zig | 2 |
| archive_create.zig | 7 |
| archive_codec.zig | 8 |
| base_encoding.zig | 2 |
| compression.zig | 10 |
| host_mime.zig | 6 |
| host_stat.zig | 1 |
| host_identity.zig | 5 |
| host_dns.zig | 4 |
| host_elf.zig | 4 |
| host_linux_modinfo.zig | 5 |
| host_ssh.zig | 4 |
| ssh_exec.zig | 10 |
| host_process_control.zig | 1 |
| host_system.zig | 8 |
| ssh_client.zig | 5 |
| regex_literal.zig | 7 |
| net_job.zig | 1 |
| temp_root.zig | 6 |
| Total | 96 |

The actual prior full-rule inventory on 111 base and 120 active files
reported 2383 and 2462 findings respectively; most remain in the paths
owned by active semantic/tooling integration. This patch targets only a
small nonoverlapping part of Z011, not the entire ZXSH curated debt row.
The exact source changes are not yet recompiled or relinted as this
branch. Retain all curated debt until full pinned lint and native
qualification on the integrated tree. Do not claim 96 passed tests or
current full-scope lint closure from a name census.
