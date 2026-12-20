err[zxsh.unsupported]: `process.stats` is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/tests/xsh/stdlib/process.xsh:12:15
    let stats = process.stats(current_pid)?
                ^^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: `process.port` is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/tests/xsh/stdlib/process.xsh:17:11
    assert (process.port(9)? |> count()) >= 0
            ^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: `process.ports` is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/tests/xsh/stdlib/process.xsh:18:11
    assert (process.ports()? |> count()) >= 0
            ^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: `process.ports` is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/tests/xsh/stdlib/process.xsh:19:11
    assert (process.ports(current_pid)? |> count()) >= 0
            ^^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: `process.stats` is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/tests/xsh/stdlib/process.xsh:53:15
    let stats = process.stats(process.current_pid()?)?
                ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: `process.stats` is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/tests/xsh/stdlib/process.xsh:58:17
    let missing = process.stats(2147483647)
                  ^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: this match subject is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/tests/xsh/stdlib/process.xsh:60:9
    match missing {
          ^^^^^^^ unsupported

err[zxsh.unsupported]: `process.stats` is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/tests/xsh/stdlib/process.xsh:64:19
    test.error_kind(process.stats(0), "pid-range")
                    ^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: `process.stats` is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/tests/xsh/stdlib/process.xsh:65:19
    test.error_kind(process.stats(2147483648), "pid-range")
                    ^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported
xsht check: 1 file in 0.02s (thread time by stage: discover 0.00s, load 0.00s, check 0.02s)
