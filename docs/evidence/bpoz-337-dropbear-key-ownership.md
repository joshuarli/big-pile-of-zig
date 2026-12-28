# BPOZ-337: disposable Dropbear peer key ownership

The exact same-image comparison of pristine main a07d7a84 and candidate
a8be2eda reproduced all nine verdicts, same three AccessDenied failures,
one daemon child connection and matching locked root password-field
classification. See [run 52239342096](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52239342096),
verified result artifact 18026813237, SHA-256
`772aeab0ae9f909449e82bf10e1ee411878090e1a84703a3772cc5db318b9b6e`,
exact Dropbear image
`sha256:c046f24fa96691be1b85282e5b09ada114a0befdf258f9b67a2f28eafa9e4588`.

The actual source path explains that asymmetry:

- The fixture's consumer `tests/peers/ssh/src/main.zig` (blob
  `e9cc23a9148d29d835ff5447698f3683fe0ddf7e`) reads the expected host
  key before calling connect except for the intentional wrong-host-key
  scenario. AccessDenied from that read does not reach the server.
- Pinned Dropbear 2026.91's
  [dropbearkey.c](https://github.com/mkj/dropbear/blob/DROPBEAR_2026.91/src/dropbearkey.c#L361-L370)
  Git blob `99e631fbe304cb9450fd71428fc8cf5ff5e4b4c6` creates the
  generated .pub via exclusive open with owner-read/write mode 0600.
  Its private-key generator does the same. The original Docker run
  used container root while the host consumer ran as the ordinary
  runner, giving the host an unreadable mode-0600 public key.
- The pinned
  [username admission code](https://github.com/mkj/dropbear/blob/DROPBEAR_2026.91/src/svr-auth.c#L230-L340)
  checks account existence, server UID, root-login policy, group and
  shell; it does not reject a locked password field on the public-key
  path. A locked field is compatible with a key-only fixture. Do not
  unlock the account or change the host.

Both existing peer and rekey keygen routes now invoke one fixture-only
helper with the invoking host UID/GID and retain the donor's mode 0600
for private and public files. The helper fails closed on absent,
unreadable, empty, symlinked or wrong-owner/wrong-mode keys; no chmod of
key material to broaden access. Normal and special short-rekey Dropbear
servers explicitly disable password authentication via their existing
`-s` option. Root's disposable .ssh directory is mode 0700; no account
creation, unlocking, credential modification, library or test-verdict
change.

Source checks: all four shell scripts parse; actual mock Docker argument
verification passed a generated 0600 owned pair and refused four negative
controls (0644 public, missing public, empty public, symlink public).
These are helper controls, not a native peer qualification. The next
hosted proof must reproduce the old root keygen unreadable .pub on a
nonroot runner with the exact pinned repaired image, verify same-image
invoking-UID keygen metadata, establish real key-only server admission
and wrong-key/password-only rejection, run the existing full nine peer
cases (including actual Dropbear cancel, not skipped as pass), and run
the four mandatory rekey cases. Native AMD64 only; no macOS claim.
