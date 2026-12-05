proc caller(cb: Pure) -> Int { let _ = cb.call(); 42 }
pure value() -> Int { 7 }
print ${caller(value)}
