# 0 [d1|hook]
on term [process, fs, error, io, time] {
  print "hook"
  time.sleep(400ms)
}
defer {
  print "d1"
  let r: Result[Unit] = within 200ms {
    let all = [1] |> par-map(jobs: 2) { |n|
      let q = run sh -c r"kill -TERM $PPID; sleep 0.3" | run cat
      print "never"
      n
    } |> collect()
    print "never"
  }
}
exit 0
