let pool = net.pool(name: "net-contract", max_idle_per_host: 1, idle_timeout: 1s)?
print f"name={pool.name}"
print f"idle={pool.max_idle_per_host}"
print f"timeout_ms={pool.idle_timeout_ms}"
net.close_pool("net-contract")
print "closed"
