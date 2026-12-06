# Origin: BPOZ-249, XSH 2c92eebef src/runtime/eval/lowered_run/module_net.rs: a batch reads every item before any transfer, and an item it cannot read stops the script.
let items: List[Record] = [{method: "GET", url: "http://127.0.0.1:1/"}, {url: "http://127.0.0.1:1/"}]
print "before"
let result = net.request_many({requests: items, concurrency: 0})
print "after"
