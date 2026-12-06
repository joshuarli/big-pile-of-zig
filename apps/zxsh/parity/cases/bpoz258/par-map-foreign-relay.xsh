# Origin: BPOZ-258, XSH 2c92eebef tests/xsh/resource-ownership.xsh:509-519: relaying the caller's stream from a multi-worker par-map worker fails with stream-owner at the delegating yield.
stream numbers() -> Stream[Int] { yield 1 }
stream relay(source: Stream[Int]) -> Stream[Int] { yield @source }
assert (relay(numbers()) |> collect()) == [1]
let parent = numbers()
let results = [1, 2] |> par-map(jobs: 2) { |_| relay(parent) |> collect() } |> collect()
assert results.len() == 2
