proc p(cb: proc() -> Int) { without time { let _ = cb() } }
