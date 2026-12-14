pure bad() -> Result[Map[Int], Str] { Err("nope") }
print "before"
for {key, value} in bad() { print $key $value }
print "after"
