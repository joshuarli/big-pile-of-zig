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
