# Experimental Linux fleet comparison

Rust remains the production default. From the repository root, use trusted local
repositories, retained binaries and the matching Linux parity selection receipt.
Omit `--compare-zxsh` to measure Rust alone. The host needs Python 3.11+,
`perf-gate-ready`, Git, tar and the running `bpoz-linux-fixtures` Docker fixture
with the checkout and binaries mounted at the same paths.

```sh
python3 -I scripts/zxsh-fleet.py --receipt "$SELECTION" --xsh "$XSH" \
  --stuff "$STUFF_REPO" --buildlib "$BUILDLIB_REPO" --compare-zxsh "$ZXSH"
docker exec --user 1000:1000 --workdir "$PWD" bpoz-linux-fixtures \
  python3 -I scripts/test-zxsh-fleet.py
```

The script checks executable digests and archives pinned commits into the printed
`.work/tmp` directory. It calls the unchanged XSH entry points directly. This
excludes production launcher selection, warm caches, remote services and fleet
writes. Each process has a fresh home, project and temp directory. Keep
`inputs.json`, `samples.jsonl` and `summary.json` together. Samples retain raw
streams, child status, filesystem inventory and resource counters. A nonzero
exit or missing summary invalidates a comparison.

## Cold process baseline

On 2026-12-20 runner `fc63d0fe` used Stuff `3bc0b34c` and Buildlib
`57aabfcf` with these x86_64 Linux musl artifacts.

| Interpreter | Bytes | SHA-256 |
| --- | ---: | --- |
| Rust verification `6aa5a740` | 58,938,288 | `3287e6b162d311e256074773ef5e2ba5c9d9f39dbeb1839d8ee1c9f248583e34` |
| ZXSH ReleaseSafe `a346ecd4` | 69,544,136 | `7ce7d560e2c4fb834af745e66ceb566a1ccc09d6bddd483b3afcb0f86d9f7626` |

Six pairs per case alternate launch order. CPU is median user plus system time
including waited-for children. RSS is the median largest individual process
peak from Linux wait4. Cache counts logical prepared-file bytes. Columns give
Rust / ZXSH. The ratio is median paired ZXSH CPU divided by Rust CPU with the
observed range. The busy host precludes an absolute latency claim.

| Case | CPU ms | RSS MiB | CPU ratio (range) | Cache bytes |
| --- | ---: | ---: | ---: | ---: |
| Repomod ninja | 2018.7 / 962.9 | 479.5 / 508.7 | 0.477 (0.457–0.486) | 1966573 / 0 |
| Missing tool | 2151.6 / 1018.7 | 537.1 / 498.9 | 0.472 (0.435–0.502) | 1966573 / 0 |
| PR titles | 2333.8 / 1618.7 | 479.9 / 493.3 | 0.690 (0.625–0.820) | 2001518 / 0 |
| Buildlib ready | 84.9 / 23.2 | 38.2 / 21.5 | 0.272 (0.239–0.297) | 369994 / 0 |
| Child exit 7 | 90.5 / 24.4 | 38.3 / 21.5 | 0.277 (0.262–0.351) | 369994 / 0 |
| Timeout | 91.3 / 28.4 | 38.3 / 21.5 | 0.314 (0.279–0.354) | 369994 / 0 |
| SIGTERM | 66.6 / 19.7 | 38.5 / 21.5 | 0.299 (0.286–0.308) | 369994 / 0 |

All 42 pairs agreed on exit and stderr. Repomod stdout matched byte for byte
for the Gluon producer, missing tool (empty list, status 1) and 32 violations
from 64 PR titles (4,894 input bytes). Buildlib JSON matched after validating
and removing timestamp, duration and isolated cwd. Its one shell check passed
with the selected environment and closed input, failed on exit 7 without
leaking child output, and timed out at one second. Both failure reports exited
1. Sending SIGTERM after the shell launched a sleeper produced the interruption
diagnostic, empty stdout and signal death. The Linux subreaper found no live
descendants after a 100 ms grace period. Rust wrote prepared files under
`~/.cache/xsh/prepared`. ZXSH used more peak memory on ninja and titles.

Local run `zxsh-fleet-81690zmw` recorded 84 samples. SHA-256 of `samples.jsonl`
was `c0f9e5011453388a609d6d987bcbf817ae12f5dcfe5c697c04265020cfeb2d99`.
