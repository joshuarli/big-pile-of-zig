# Pinned Rust ends this with 3, d319a678 and a181c6c5 with 0, PR 169 with 3 (by timing: job 2 fails while job 1 is in
# its long expression, which then ends in a fault).
proc work() [process, error] -> Result[Unit] {
  let long = "ab".repeat(20000000)
  let all = [1, 2] |> par-map(jobs: 2) { |n|
    if n == 2 { run false }
    let size = long.upper().byte_len() / (n - 1)
    size
  } |> collect()
  Ok()
}
let r = work()
if r is Err(_) { print "err" }
print "end"
