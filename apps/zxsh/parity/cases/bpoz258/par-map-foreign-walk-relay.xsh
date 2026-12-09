# Origin: BPOZ-258, XSH 2c92eebef tests/xsh/resource-ownership.xsh:530-536: relaying the caller's fs.walk stream from a multi-worker par-map worker fails with stream-owner at the delegating yield.
stream relay(source: Stream[FsEntry]) -> Stream[FsEntry] { yield @source }
let parent = fs.walk(p".")?
let results = [1, 2] |> par-map(jobs: 2) { |_| relay(parent) |> collect() } |> collect()
assert results.len() == 2
