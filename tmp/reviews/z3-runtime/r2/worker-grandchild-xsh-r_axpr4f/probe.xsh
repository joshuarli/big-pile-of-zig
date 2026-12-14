proc work() [process, fs, time, error] -> Result[Int] {
  [1, 2] |> par-map(jobs: 2) { |n|
    defer fp"clean-{n}".write("done")
    if n == 2 { time.sleep(180ms); fail "stopped" }
    run /bin/sh -c "trap 'exit 0' TERM; (trap '' TERM; sleep 0.5; touch survived) & while :; do :; done"
    n
  } |> count()
}
let result = work()
time.sleep(650ms)
print (result is Err(_)) (p"survived".exists()?)
