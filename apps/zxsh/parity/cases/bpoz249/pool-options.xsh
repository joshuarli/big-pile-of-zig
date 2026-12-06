# Origin: BPOZ-249, XSH 2c92eebef src/runtime/eval/lowered_run/module_net.rs eval_lowered_net_pool_values and lowered_run.rs NetClosePool and NetCloseAllPools: `net.pool` validates and records a pool's limits, and closing pools succeeds whether or not they were opened.
proc show(label: Str, result: Result[NetPool, Error]) [io] {
  match result {
    Ok(pool) => print f"{label}: {pool.name} {pool.max_idle_per_host} {pool.idle_timeout_ms}"
    Err(failure) => print f"{label}: error {failure.message}"
  }
}

show("default", net.pool())
show("named", net.pool(name: "named", max_idle_per_host: 1, idle_timeout: 1s))
show("positional", net.pool("positional", 4, 1500ms))
show("partial", net.pool("partial", 0))
show("timeout-only", net.pool(idle_timeout: 2s))
show("negative", net.pool("invalid", -1))
show("zero-timeout", net.pool("invalid-zero", 1, 0ms))
test.error_kind(net.pool("invalid", -1), "net-pool")?
test.error_kind(net.pool("invalid-zero", 1, 0ms), "net-pool")?
show("again", net.pool("named", 2, 5ms))
net.close_pool("named")?
net.close_pool("never-opened")?
net.close_pool()?
net.close_all_pools()?
net.close_all_pools()?
print "closed"
