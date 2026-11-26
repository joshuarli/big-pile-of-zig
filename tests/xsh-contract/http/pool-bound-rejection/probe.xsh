let negative = net.pool("invalid", -1)
let zero_timeout = net.pool("invalid-zero", 1, 0ms)
print f"negative_rejected={negative is Err(_)}"
print f"zero_timeout_rejected={zero_timeout is Err(_)}"
let valid = net.pool("valid", 1, 1ms)?
print f"timeout_ms={valid.idle_timeout_ms}"
net.close_all_pools()
print "closed"
