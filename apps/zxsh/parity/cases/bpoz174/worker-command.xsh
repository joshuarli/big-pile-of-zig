proc work(which: Int) [process, error] -> Result[Int] {
  [1, 2] |> par-map(jobs: 2) { |n|
    if n == 2 {
      if which == 1 { run sh -c "exit 7" } else { assert false, "worker failed" }
    }
    run sleep 0.1
    n
  } |> count()
}
for which in [1, 2] {
  match try { work(which)? } {
    Err(failure) => print ("status 7" in failure.message) ("worker failed" in failure.message)
    Ok(_) => print "unexpected"
  }
}
