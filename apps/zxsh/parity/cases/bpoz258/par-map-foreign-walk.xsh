# Origin: BPOZ-258, XSH 2c92eebef tests/xsh/resource-ownership.xsh:546-555: collecting the caller's live fs.walk stream in a multi-worker par-map worker fails with stream-owner.
let parent = fs.walk(p".")?
let _ = [1, 2] |> par-map(jobs: 2) { |_| parent |> collect() }
