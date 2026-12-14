proc work() [process, fs, time, error] -> Result[Int] {
  [1, 2] |> par-map(jobs: 2) { |n|
    defer fp"clean-{n}".write("done")
    if n == 2 { time.sleep(100ms); fail "stopped" }
    let plan = process.command_argv(p"/bin/sh", ["sh", "-c", "sleep 0.4; touch child-finished"])
    let _ = process.run(plan)
    p"continued".write("yes")?
    n
  } |> count()
}
match work() {
  Ok(count) => print (count)
  Err(failure) => print (failure.message)
}
print (p"clean-1".exists()?) (p"clean-2".exists()?) (p"continued".exists()?) (p"child-finished".exists()?)
