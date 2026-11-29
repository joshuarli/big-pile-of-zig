proc step() -> Result[Unit] {
  fail "broken"
}
step()
print "unreachable"
