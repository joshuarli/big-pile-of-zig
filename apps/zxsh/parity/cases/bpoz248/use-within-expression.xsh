# Origin: BPOZ-248, XSH 2c92eebef tests/xsh/resource-ownership.xsh: a NetJob is waited twice in one expression.
let job = net.start({method: "GET", url: "https://example.test/resource"})?
let _ = [job.wait(), job.wait()]
