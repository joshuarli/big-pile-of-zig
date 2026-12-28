# BPOZ-314: fresh diagnostic native serial tee replay

The intermittent loaded failure remains open. This receipt is **not** the
original 40-trial/30-hog four-CPU experiment or final native qualification.
It tests the unchanged exact b293 test from the newly built diagnostic source
5ede56077bb4ad90232b7aa54f4775842647c6e4, tree
d5a3d6c3f37fd27343eae4118609bed160ac7480, native x86-64 static musl ReleaseSafe.
The diagnostic executable bytes differ from the earlier full proof receipt;
no native approval is inherited.

- Candidate zxsht SHA-256 63c8ea5fc53674f03b084cc3e8ab0ee9d92f9331aef6f235e72187049688077e,
  zxsh 85fab28c92d4d875ac0fd361abc8efed91ea7b90073271fa2d506068744fb0b8.
  Artifact 18023137733, run 52228230093, verified ZIP SHA-256
  3c58434ae7423ce4f367fc4037f0921e8dce7f094e9833e6965aa6123042e5b7.
- Reference: actual published b29303014216eda9e3ec3625f37d1b89d9003c34,
  not its source-built verification artifact. xsht 8083ce60ddf32bf51e7036a4b2a30a996f99e1eebede9d4e1d82bdfced582fa7.
- Exact six b293 Git blobs: xsht-config.ini 6303f4dfefd5b4112e5a8feb91ca75391a3f9498;
  core/lib/gnu.xsh b63b855acadd5be486d65fc131c005623fdf3092;
  core/tee.xsh 2169bd15a4ed6de92dd88b7ca909359672f9c295;
  core/tests/support/uu.xsh 69b2969f98e01e0b5437618602bdfcb87f129784;
  core/tests/support/uu-launch.xsh 69a81ed264bff925a9bc1cf61d24bef697b3bbc3;
  core/tests/test-uu-tee.xsh 910a9984ada21615ed865cea6347e094099a6429.
- The focused checkout contained these exact files and empty unrelated
  test_roots directories, so the original unmodified selected test and real
  imported applet executed. Initial invalid invocation combining --exact-id
  with a FILTER and then missing unrelated test_roots correctly refused in
  both tools; corrected invocation preserved exact config and selected test.

For each arm, in a fresh isolated TMPDIR and with XSH_PREPARED_CACHE=off,
run the real runner with:

    test --exact-id core/tests/test-uu-tee.xsh::test_uu_tee_linux_only_pipe_error_warn_nopipe_3 --jobs 1 --events-jsonl EVENT_FILE --keep-temp

Nine trials per arm, alternating candidate/reference order. All 18 terminal
case events passed and run statuses were 0. Every retained tee_file_out_a
had exactly 588,895 bytes and SHA-256
b2bc7d3f8b652d2ec96865b68ad8f80e22cca174abe1aed7889e242a747d590f.
Raw normalized event/file receipt [bpoz-314-b293-serial.json](bpoz-314-b293-serial.json)
SHA-256 38fcef18969d032c329fb3a5b5cd2804ddceb12591540fb7413de7d9bb6cbddc.
No timing comparison is made because this was a shared host. Original timeout
and protected test remain unchanged. Next: isolated four-CPU loaded replay
on genuine native host with source-bound tools; preserve first actual failure.
