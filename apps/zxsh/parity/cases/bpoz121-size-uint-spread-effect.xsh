proc side() [io] -> Int { 1 }
pure f(x: UInt) -> Int { x }
proc outer() [error] { let _ = f(@[side()]) }
