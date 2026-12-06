proc a() -> Str { io.stdin_text() ?? "" }
pure b() -> Str { io.stdin_line() ?? "" }
let c = io.stdin_line(1)
let d: Str = io.stdin_text()
