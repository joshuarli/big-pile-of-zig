err[zxsh.unsupported]: a non-scalar schema argument is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/non-empty.xsh:32:21
    let names: Argv = items.require()?
                      ^^^^^^^^^^^^^^^ unsupported

err[check.type-mismatch]: type mismatch
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/non-empty.xsh:60:22
    let maybe: Argv? = ["only"]
                       ^^^^^^^^ expected NonEmpty[Str]?, found List[Str]

err[check.validated-literal]: an empty list literal is not a NonEmpty[Str]
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/non-empty.xsh:67:36
    let extended: Argv = argv.extend([])
                                     ^^ write at least one element outside an `@` splice

err[check.type-mismatch]: type mismatch
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/non-empty.xsh:71:21
    let upper: Argv = [word.upper() for word in pushed]
                      ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ expected NonEmpty[Str], found List[Str]

err[zxsh.unsupported]: a compound assignment to NonEmpty is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/non-empty.xsh:84:3
    grown += ["b"]
    ^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: a compound assignment to NonEmpty is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/non-empty.xsh:85:3
    grown += []
    ^^^^^^^^^^^ unsupported

err[check.membership-type]: membership requires List, Set, Map, Record, Str, Bytes, Path, or env.PATH
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/non-empty.xsh:109:18
    assert "-c" in argv
                   ^^^^ membership requires List, Set, Map, Record, Str, Bytes, Path, or env.PATH

err[check.membership-type]: membership requires List, Set, Map, Record, Str, Bytes, Path, or env.PATH
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/non-empty.xsh:110:21
    assert "x" not in argv
                      ^^^^ membership requires List, Set, Map, Record, Str, Bytes, Path, or env.PATH

err[check.stream-input]: structured pipelines require Stream or List input
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/non-empty.xsh:113:22
    for index, word in argv {
                       ^^^^ structured pipelines require Stream or List input

err[zxsh.unsupported]: a non-scalar schema argument is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/non-empty.xsh:132:31
    let checked = plain.require(Argv)?
                                ^^^^ unsupported

err[zxsh.unsupported]: a union of these types is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/non-empty.xsh:180:13
    let word: Union[NonEmpty[Str], Int] = names
              ^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: a union of these types is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/non-empty.xsh:188:26
    assert dynamic.require(Union[NonEmpty[Str], Int]) is Err(_)
                           ^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported
xsht check: 1 file in 0.01s (thread time by stage: discover 0.00s, load 0.00s, check 0.01s)
