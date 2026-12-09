# Origin: BPOZ-258, XSH 2c92eebef tests/xsh/resource-ownership.xsh:185-199: producer calls in a list literal are lazy stream values; a loop collects or takes from each, and a spliced list of spawned children is yielded.
stream nums(n: Int) -> Stream[Int] {
  yield n
  yield n + 1
}
stream listed() [process, error] -> Stream[ProcessHandle] {
  yield @[spawn run sleep 30 ?, spawn run sleep 30 ?]
}
stream kids() [process, error] -> Stream[ProcessHandle] {
  yield spawn run sleep 30 ?
}
for source in [nums(1), nums(10)] {
  let values = source |> collect()
  print f"{values.len()} {values[0]}"
}
for source in [nums(5), nums(7)] {
  let first = source |> take(1)
  print f"{first.len()} {first[0]}"
}
for source in [listed(), kids()] {
  let children = source |> collect()
  for child in children {
    defer child.cancel(kill_after: 0ms)
    print (process.list()? |> any .pid == child.pid)
  }
}
