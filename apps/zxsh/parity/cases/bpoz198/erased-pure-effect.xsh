proc caller(cb: Pure) [] -> Int { forwarding(cb) }
proc forwarding(cb: Pure) -> Int { let _ = cb.call(); 42 }
