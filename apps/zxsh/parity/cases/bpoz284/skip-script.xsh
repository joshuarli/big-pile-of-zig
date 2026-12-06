proc skip_now(reason: Str) [error] -> Result[Unit, Error] {
  test.skip(reason)
}

print "before"
skip_now("outside a test")?
print "after"
