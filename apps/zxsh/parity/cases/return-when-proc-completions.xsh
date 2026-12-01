proc left(marker, early: Bool) { return Ok(2) when early; 3 }
proc right(marker, early: Bool) { return 5 when early; Ok(7) }
print ${left("tag", true)?} ${left(1, false)?} ${right(2, true)?} ${right("tag", false)?}
