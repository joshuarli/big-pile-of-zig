# Origin: BPOZ-249, XSH 2c92eebef src/runtime/eval/lowered_run/module_net.rs: a batch whose items are not records stops the script before its concurrency is read.
print "before"
let result = net.download_many({downloads: [1, 2], concurrency: 0})
print "after"
