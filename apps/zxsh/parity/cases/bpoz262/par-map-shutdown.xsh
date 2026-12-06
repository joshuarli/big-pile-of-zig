# Origin: tests/xsh/par-map-stop.xsh in Rust XSH 2c92eebef. A SIGTERM while
# par-map workers wait on their children gives the stage up: every child is
# stopped, nothing a worker buffered is written, and the script ends with
# status 3 and no diagnostic.
let done = [1, 2, 3, 4] |> par-map(jobs: 4) { |n|
  if n == 1 {
    time.sleep(200ms)
    process.kill(process.current_pid()?, signal: "TERM")
  }
  run sleep 30
  n
} |> count()
print f"finished {done}"
