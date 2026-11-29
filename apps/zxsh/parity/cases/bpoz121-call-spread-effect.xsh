proc side() [io] -> Int { 1 }
pure f(x: Int) -> Int { x }
proc outer() [error] { let _ = f(@[side()]) }
