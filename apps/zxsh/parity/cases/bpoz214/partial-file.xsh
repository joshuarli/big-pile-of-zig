proc fails() {
  error.fail("boom")
}

proc write_then(target: Path, fail: Bool) -> Result[Int] {
  target.write("partial")
  errdefer target.remove()
  if fail { fails() }
  1
}

let kept = p"./kept"
let dropped = p"./dropped"
assert write_then(kept, true) != Ok(1)
assert ! kept.exists()?
assert write_then(kept, false) == Ok(1)
assert kept.read_text()? == "partial"
assert write_then(dropped, true) != Ok(1)
assert ! dropped.exists()?
print "end"
