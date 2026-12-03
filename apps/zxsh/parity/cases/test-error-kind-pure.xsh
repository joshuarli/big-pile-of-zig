pure check() -> Result[Unit] { test.error_kind("abc".parse_int(), "parse-int") }
check()?
print "ok"
