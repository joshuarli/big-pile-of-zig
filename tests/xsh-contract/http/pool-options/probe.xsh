let first = net.pool(name: "http-pool-a", max_idle_per_host: 2, idle_timeout: 250ms)?
let second = net.pool(name: "http-pool-b", max_idle_per_host: 8, idle_timeout: 3s)?
print f"name={first.name}"
print f"idle={first.max_idle_per_host}"
print f"timeout_ms={first.idle_timeout_ms}"
print f"name={second.name}"
print f"idle={second.max_idle_per_host}"
print f"timeout_ms={second.idle_timeout_ms}"
net.close_all_pools()
print "closed"
