# 3 [end]
defer {
  let t: Result[Unit] = try {
    let l = [1, 2] |> par-map(jobs: 2) { |n| run sleep 0.4; run sleep 0.6; n } |> collect()
  }
  exit 0
}
run sh -c r"(sleep 0.2; kill -INT $PPID; sleep 0.4; kill -TERM $PPID) >/dev/null 2>&1 &"
print "end"
