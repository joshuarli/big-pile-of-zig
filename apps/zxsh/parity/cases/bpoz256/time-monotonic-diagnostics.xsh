proc f() -> Int { time.monotonic() ?? 0 }
pure g() -> Int { time.monotonic() ?? 0 }
let x = time.monotonic(1)
let y: Int = time.monotonic()
