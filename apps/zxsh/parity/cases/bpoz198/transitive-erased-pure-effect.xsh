proc caller(cb: Pure) [] -> Int { forwarding(cb) }
proc forwarding(cb: Pure) -> Int { wrapping(cb) }
proc wrapping(cb: Pure) -> Int { let _ = cb.call(); 42 }
