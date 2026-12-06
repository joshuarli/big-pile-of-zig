# Origin: BPOZ-258, XSH 2c92eebef tests/xsh/resource-ownership.xsh:496-507: collecting the caller's stream in a multi-worker par-map worker fails with stream-owner.
stream numbers() [] -> Stream[Int] {
  yield 7
}
let parent = numbers()
let _ = [1, 2] |> par-map(jobs: 2) { |_|
  let items = parent |> collect()
  items.len()
}
