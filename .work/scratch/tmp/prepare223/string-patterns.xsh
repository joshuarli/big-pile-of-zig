err[zxsh.unsupported]: this text pattern is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/string-patterns.xsh:18:10
    if let f"{key}={value}" = line {
           ^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: `match` is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/string-patterns.xsh:26:3
    match line {
    ^^^^^ unsupported

err[zxsh.unsupported]: this text pattern is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/string-patterns.xsh:97:10
    if let f"{stem}.txt" = name {
           ^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: this `is` pattern is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/string-patterns.xsh:103:18
    assert name is f"{_}.txt"
                   ^^^^^^^^^^ unsupported

err[zxsh.unsupported]: this `is` pattern is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/string-patterns.xsh:104:21
    assert ! (name is f"{_}.tx")
                      ^^^^^^^^^ unsupported

err[zxsh.unsupported]: this `is` pattern is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/string-patterns.xsh:105:21
    assert ! (name is f"b{_}")
                      ^^^^^^^ unsupported

err[zxsh.unsupported]: this `is` pattern is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/string-patterns.xsh:106:21
    assert ! ("ab" is f"ab{_}ba")
                      ^^^^^^^^^^ unsupported

err[zxsh.unsupported]: this `is` pattern is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/string-patterns.xsh:107:20
    assert "abba" is f"ab{_}ba"
                     ^^^^^^^^^^ unsupported

err[zxsh.unsupported]: this `is` pattern is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/string-patterns.xsh:108:26
    assert "naïve café" is f"{_}ï{_} caf{_}"
                           ^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: `match` is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/string-patterns.xsh:126:17
    let outcome = match "id=seven" {
                  ^^^^^ unsupported

err[zxsh.unsupported]: this text pattern is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/string-patterns.xsh:138:15
      while let f"{head},{tail}" = rest {
                ^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: this text pattern is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/string-patterns.xsh:148:24
    let version = if let f"v{major:d}.{minor:d}" = found { major * 10 + minor } else { 0 }
                         ^^^^^^^^^^^^^^^^^^^^^^^ unsupported
xsht check: 1 file in 0.00s (thread time by stage: discover 0.00s, load 0.00s, check 0.00s)
