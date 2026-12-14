proc f() [process, time, fs, error] -> Result[Int] {
  errdefer { let s = run.status /bin/sh -c "sleep 0.2; touch err-done" }
  let r = within 50ms {
    time.sleep(1s)
    1
  }
  r?
}
let res = f()
print (res is Err(_)) (p"err-done".exists()?)
