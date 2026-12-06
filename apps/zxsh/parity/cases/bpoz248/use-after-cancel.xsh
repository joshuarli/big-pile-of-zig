# Origin: BPOZ-248, XSH 2c92eebef tests/xsh/resource-ownership.xsh: a NetJob local is used after cancel released it.
let job = net.start({method: "GET", url: "https://example.test/resource"})?
job.cancel()
let _ = job.wait()
