# Origin: BPOZ-258, XSH 2c92eebef tests/xsh/resource-ownership.xsh:456-466: a worker of a multi-worker par-map stage opens, relays and collects its own streams.
stream numbers() [] -> Stream[Int] {
  yield 7
  yield 8
}
stream relay(source: Stream[Int]) -> Stream[Int] { yield @source }
let results = [1, 2, 3] |> par-map(jobs: 3) { |x|
  let local = numbers()
  let items = local |> collect()
  let relayed = relay(numbers()) |> collect()
  assert items == [7, 8]
  items.len() + relayed.len() + x
}
print (results == [5, 6, 7])
