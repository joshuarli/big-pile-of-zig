err[zxsh.unsupported]: a union of these types is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/stdlib/rel_path.xsh:397:27
  pure text_or_paths(value: Union[Str, List[Path]]) -> Int {
                            ^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[check.validated-literal]: this path is absolute, so it is not a RelPath
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/stdlib/rel_path.xsh:56:10
    assert p"/x" not in listed
           ^^^^^ a RelPath is not empty, does not start with `/`, and has no `..` that leaves where it starts

err[zxsh.unsupported]: `?.` on this method is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/stdlib/rel_path.xsh:90:10
    assert maybe?.parent() == "x"
           ^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: `?.` on this method is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/stdlib/rel_path.xsh:91:10
    assert none?.parent() == null
           ^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: this method is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/stdlib/rel_path.xsh:110:17
    let renamed = rel.with_ext("a")
                  ^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: this method is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/stdlib/rel_path.xsh:118:10
    assert rel.ext() == "so"
           ^^^^^^^^^ unsupported

err[check.stream-sort]: SortKey does not support RelPath
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/stdlib/rel_path.xsh:139:43
    let sorted = [rel, joined("a", "b")] |> sort |> collect()
                                            ^^^^ SortKey does not support RelPath

err[zxsh.unsupported]: this match type pattern is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/stdlib/rel_path.xsh:398:3
    match value {
    ^^^^^^^^^^^^^ unsupported
xsht check: 1 file in 0.01s (thread time by stage: discover 0.00s, load 0.00s, check 0.01s)
