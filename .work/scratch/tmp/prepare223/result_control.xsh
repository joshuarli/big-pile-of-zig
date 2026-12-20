err[zxsh.unsupported]: `?` on this expression is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/spec/result_control.xsh:70:17
      let value = { trace = trace * 10 + 2; ready() }?
                  ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: Result propagation in a try block is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin201/tests/xsh/spec/result_control.xsh:77:21
          let value = { trace = trace * 10 + 2; refused() }?
                      ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported
xsht check: 1 file in 0.00s (thread time by stage: discover 0.00s, load 0.00s, check 0.00s)
