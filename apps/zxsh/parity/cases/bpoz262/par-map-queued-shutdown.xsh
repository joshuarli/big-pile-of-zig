# Origin: tests/xsh/par-map-stop.xsh in Rust XSH 2c92eebef. A SIGTERM from
# outside reaches a stage whose two workers still have items queued: no
# further item starts and the script ends with status 3 and no diagnostic.
run sh -c r"(sleep 0.4; kill -TERM $PPID) > /dev/null 2>&1 &"
let done = [1, 2, 3, 4, 5] |> par-map(jobs: 2) { |n|
  run sleep 30
  n
} |> count()
print f"finished {done}"
