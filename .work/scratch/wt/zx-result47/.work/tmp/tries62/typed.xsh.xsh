err[runtime.error]: expected Result[List[Int], Stop], found Result
  typed.xsh:2:34
  let x: Result[List[Int], Stop] = try { [1, 2] |> repeat(9223372036854775807) }
                                   ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
err: type-error: expected Result[List[Int], Stop], found Result
executable: /home/josh/repos/big-pile-of-zig/.work/tmp/xsh-oracle/zxsh-reference-b885384d17d7ab6c83df5121c7bbee2c48da5014d3b567712c93fd42160c2760/target/x86_64-unknown-linux-musl/verification/xsh
at typed.xsh:2:34-2:79
