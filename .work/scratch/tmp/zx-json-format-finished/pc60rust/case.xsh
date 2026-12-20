run sh -c r"(sleep 0.4; kill -TERM $PPID) > /dev/null 2>&1 &"
let done = [1, 2] |> par-map(jobs: 2) { |n|
  let result = try run.capture --text sleep 3
  if result is Err(_) { print "recovered" }
  n
} |> count()
print f"finished {done}"
