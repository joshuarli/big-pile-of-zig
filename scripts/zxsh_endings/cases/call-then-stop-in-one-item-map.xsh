# 3 []
proc w() { let x = 1 }
run sh -c r"(sleep 0.2; kill -TERM $PPID) >/dev/null 2>&1 &"
let l = [1] |> par-map(jobs: 2) { |n|
  w()
  time.sleep(500ms)
  n
} |> collect()
print "no"
