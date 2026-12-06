let done = [1, 2, 3, 4] |> par-map(jobs: 4) { |n|
  if n == 1 {
    time.sleep(200ms)
    process.kill(process.current_pid()?, signal: "TERM")
  }
  run sleep 3.0909
  n
} |> count()
print f"finished {done}"
