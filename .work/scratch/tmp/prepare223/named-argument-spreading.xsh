err[zxsh.unsupported]: named argument spreads is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/named-argument-spreading.xsh:174:24
    assert "abc".replace(...{from: "b", with: "X"}) == "aXc"
                         ^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[check.arity]: missing required parameter `with`
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/named-argument-spreading.xsh:174:10
    assert "abc".replace(...{from: "b", with: "X"}) == "aXc"
           ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ missing required parameter `with`

err[zxsh.unsupported]: a named spread in this call is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/named-argument-spreading.xsh:175:21
    assert shlex.join(...{argv: ["a", "b"]}) == "a b"
                      ^^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: this error constructor is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/named-argument-spreading.xsh:297:17
    let failure = SpreadPayload.Bad(...{code: 3, message: "supplied"})
                  ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: this match pattern is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/named-argument-spreading.xsh:298:10
    if let .Bad {code: code, message: message} = failure {
           ^^^^ unsupported

err[check.unresolved-name]: unresolved name `code`
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/named-argument-spreading.xsh:299:12
      assert code == 3
             ^^^^ unresolved name

err[check.unresolved-name]: unresolved name `message`
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/named-argument-spreading.xsh:300:12
      assert message == "supplied"
             ^^^^^^^ unresolved name

err[zxsh.unsupported]: argument spreads to a dynamic module is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/named-argument-spreading.xsh:318:23
    assert loaded.total(...{first: 1, third: 3}) == 24
                        ^^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: named argument spreads is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/named-argument-spreading.xsh:322:33
    assert "alphabet".starts_with(...{prefix: "alpha"}) == true
                                  ^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: named argument spreads is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/named-argument-spreading.xsh:323:31
    assert "alphabet".ends_with(...{suffix: "bet"}) == true
                                ^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: a named spread in this call is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/named-argument-spreading.xsh:324:26
    assert "alphabet".find(...{needle: "pha"}) == 2
                           ^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: named argument spreads is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/named-argument-spreading.xsh:325:28
    let failure = error.fail(...{message: "spread failure"})
                             ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: a named spread in this call is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/named-argument-spreading.xsh:338:55
    archive.compress(source, compressed, format: .Gzip, ...{collision: replace})
                                                        ^^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: a named spread in this call is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/named-argument-spreading.xsh:339:44
    archive.decompress(compressed, restored, ...{collision: replace})
                                             ^^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: named argument spreads is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/named-argument-spreading.xsh:345:16
    target.write(...{data: "spread"})
                 ^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: named argument spreads is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/named-argument-spreading.xsh:348:16
    target.write(...options)
                 ^^^^^^^^^^ unsupported

err[zxsh.unsupported]: named argument spreads is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/named-argument-spreading.xsh:352:38
    assert "quick-start".close_matches(...{candidates: names, limit: 1}) == ["quickstart"]
                                       ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: this method is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/named-argument-spreading.xsh:352:10
    assert "quick-start".close_matches(...{candidates: names, limit: 1}) == ["quickstart"]
           ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: named argument spreads is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/named-argument-spreading.xsh:353:45
    assert "quick-start".close_matches(names, ...{cutoff: 0.8}) == ["quickstart"]
                                              ^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: this method is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/named-argument-spreading.xsh:353:10
    assert "quick-start".close_matches(names, ...{cutoff: 0.8}) == ["quickstart"]
           ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: named argument spreads is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/named-argument-spreading.xsh:355:45
    assert "quick-start".close_matches(names, ...both) == ["quickstart"]
                                              ^^^^^^^ unsupported

err[zxsh.unsupported]: this method is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/named-argument-spreading.xsh:355:10
    assert "quick-start".close_matches(names, ...both) == ["quickstart"]
           ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported
xsht check: 1 file in 0.01s (thread time by stage: discover 0.00s, load 0.00s, check 0.01s)
