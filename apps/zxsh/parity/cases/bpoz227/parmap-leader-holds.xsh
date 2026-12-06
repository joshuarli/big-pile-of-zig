proc work() [process, fs, time, error] -> Result[Int] {
  [1, 2] |> par-map(jobs: 2) { |n|
    if n == 2 {
      run /bin/sh -c "until [ -e ready ]; do sleep 0.01; done"
      fail "stopped"
    }
    run /bin/sh -c "trap '' TERM; (until [ -e go ]; do sleep 0.01; done; touch survived) >/dev/null 2>&1 & touch ready; while :; do :; done"
    n
  } |> count()
}
let result = work()
p"go".write("")?
time.sleep(400ms)
print (result is Err(_)) (p"survived".exists()?)
