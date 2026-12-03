proc pick(marker, flag: Bool) { return Ok(2) when flag; Ok(3) }
let _ = pick(1, false)
