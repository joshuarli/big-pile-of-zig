proc p(cb: proc() [time] -> Int) [time] { without time { let _ = cb() } }
