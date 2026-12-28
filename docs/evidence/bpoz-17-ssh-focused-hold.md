# BPOZ-17 SSH focused qualification: hold

[Run 52235470250](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52235470250)
job 161532668865 exercised exact source
`a8be2edafd47d6449b2a18888e4b7bc79d82c398` (tree
`4a71607fb099d37659c9ca738b111f868ad221d3`) in pinned image inputs
`7ec953cf5a9b95266318bf4b1534c1fd266b77a6` (image ID
`sha256:34404dc2b3bf08c891e7e124af83db77e9105b84d6b123aa507b268eb152c929`).
The archived exact [result ZIP](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52235470250/artifacts/18026142398)
is 14,948 bytes, 28 files, SHA-256
`efeab3a413c449b5b2621dd41fcd37cc6040fea4666609e0281be16661af3e2b`.
It was independently downloaded, checked and parsed.

- Pinned Zig 0.17.1 native x86-64 musl package unit lane 30/30 build steps;
  existing unit-suite single skips remain explicit in its raw log.
- Native key parser safety Debug and ReleaseSafe 40/40 each, no skips.
- Real local OpenSSH 1/1, no skips.
- Native M4 exported consumer, fresh and relocated with independent empty
  caches and external egress denied: pass1, fail0, skip0, unavailable0.
- Supplemental host Docker peer lane: pass6, fail3, skip0. OpenSSH all four,
  Dropbear host-key-reject and malformed KEXINIT reject passed. Dropbear
  handshake, exec and cancel each exited 1 and logged exactly
  `ssh-peers: ERROR AccessDenied`. Host rekey was not reached.

The peer harness (`0aa77af8c2d8e099b63763b2d030cf71eab6ad03`), Dropbear
Dockerfile (`eb7cd556f72282111b977f428c6d60abbc1f3c06`) and entrypoint
(`e9b674472ea6aec0f0c4615e505975655eda2a86`) are byte-identical on
the candidate and pristine main `a07d7a84c503e6099de165be6060439abe3bd890`.
The image build log installed pinned Dropbear 2026.91-r0, despite the
historical local image tag 2025.88. Its entrypoint stages the generated
authorized key, then starts the server with root-account admission governed
by the pinned image. The first run retained container identifiers, but not
daemon output, so neither account state nor candidate regression is known.

The staged diagnostic workflow runs the two exact revisions sequentially
on one AMD64 host, existing harness and fixture unchanged except additive
observations before cleanup; it compares actual identical Dropbear image
IDs, records redacted daemon output and a classified account field (never
the actual shadow credential), and does not upload generated private keys.
It does not modify accounts or auth policy, skip failed cases, or qualify
the candidate on a matching baseline failure. The next action depends on
the actual daemon error and both result records. M4 and the native unit
results remain genuine passes; SSH-specific debt promotion stays held.

## First baseline reproduction

[Run 52238417803](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52238417803),
job 161542061419, exact diagnostic workflow `501607e1aee807e73d22c68e15ad047146533882`.
The [result ZIP](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52238417803/artifacts/18027705589)
is 5182 bytes, SHA-256
`44f01514270b53af494ede213e20b85b40992446c8648e1133d8233919a98aa8`; downloaded
and verified independently. Both pristine baseline and candidate exited 1,
with equal parsed results JSON (all nine rows identical; pass6/fail3/skip0).
The same Dropbear trio returned AccessDenied. Both daemon records contain
startup, a child connection and "Exit before auth ... Exited normally";
both root password fields classified locked. This is an observation, not
proof that account state caused the rejection.

The workflow correctly failed an additional identity check: the identical
pinned Dropbear recipe was independently built twice and produced different
actual IDs, baseline
`sha256:263b60643c16d2c43096504b12b5431a016032e36c5c099d9a5810af57d50aa2`,
candidate
`sha256:8215cd3c4e241a7b687736c8c531385ff5d34342d5dcafabac23c7eac6a6895f`.
Thus it reproduces the preexisting failure, but is not a same-image proof.

The corrected diagnostic builds the baseline Dropbear image once and
asserts its actual immutable identity before and after both arms; the
candidate reuses that existing exact image rather than rebuilding it.
The existing source harness receives three additive hunks only: image
reuse; pre-run identity receipt; pre-cleanup observations. The actual
client cases and verdicts remain unchanged; image reuse does not alter
accounts, server arguments or tests. If both arms fail identically on the
same image, the supplemental fixture remains explicitly failed and separate
from native package/M4 qualification. No Docker peer or rekey pass claim.

## Same-image baseline reproduction: confirmed

[Run 52239342096](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52239342096),
job 161544983245, exact staged workflow
`76fde8accc4c2f1db85cfa73bdb241c41e153f0f`. The
[result ZIP](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52239342096/artifacts/18026813237)
is 6528 bytes, SHA-256
`772aeab0ae9f909449e82bf10e1ee411878090e1a84703a3772cc5db318b9b6e`;
downloaded and verified independently. The candidate explicitly reused the
baseline-built image. All four actual ID receipts (pre-run and daemon
container image, both arms) equal
`sha256:c046f24fa96691be1b85282e5b09ada114a0befdf258f9b67a2f28eafa9e4588`.

Both baseline and candidate exit1, pass6/fail3/skip0; all nine parsed case
records equal, including identical three AccessDenied Dropbear failures
and passing host-key rejection. Both root account password-field
classifications are locked, and both server logs record startup, one
child connection, and exit before auth normally. Account state was not
changed, and no causal assertion about account lock is established.
The workflow correctly exits failed after reporting `same-verdicts True`,
not after the image-identity check. Native SSH unit/parser/local-peer
and native M4 pass receipts from the earlier exact candidate run remain
valid. The supplemental Dropbear fixture's failure demonstrably predates
the candidate, and rekey remains **not executed**. A separate fixture
diagnostic/repair is needed before any supplemental Dropbear qualification
claim. The source debt merge decision belongs to the coordinator; no
existing SSH security, admission, peer or rekey test verdict is weakened.
