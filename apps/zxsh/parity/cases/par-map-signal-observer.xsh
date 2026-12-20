proc capture() -> Result[Unit, Error] {
  let result = run.capture --text sleep 3
  Ok(())
}
run sh -c r"(sleep 0.4; kill -TERM $PPID) > /dev/null 2>&1 &"
let done = [1, 2] |> par-map(jobs: 2) { |n|
  let result = capture()
  if result is Err(_) { run sh -c "echo recovered >&2" }
  n
} |> count()
print f"finished {done}"
