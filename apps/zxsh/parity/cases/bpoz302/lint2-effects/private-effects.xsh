# Reads the clock [UTC].
proc clock(offsets: List[Int] = [1, 2]) [time] -> Int { let _ = time.now(); offsets.len() }
proc caller() -> Int { clock() }
