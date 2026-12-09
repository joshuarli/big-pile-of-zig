proc caller(cb: Pure) -> Int {
  without fs { forwarding(cb) }
  42
}
proc forwarding(cb: Pure) { let _ = cb.call() }
