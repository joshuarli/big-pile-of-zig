
proc required_root() [error] -> Result[Str] {
  fail "ROOT is not configured"
}

print "TOP-LEVEL"

cli main build(root: Str = required_root()?) [error, io] {
  print f"BODY {root}"
}
