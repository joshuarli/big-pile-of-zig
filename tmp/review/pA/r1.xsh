error E = Missing(code: Int)
pure good() -> Result[Map[Int], E] { {first: 4} }
pure bad() -> Result[Map[Int], E] { Err(.Missing(code: 7)) }
let wrapped = good()
print ${[entry.value for entry in wrapped].len()}
let w2 = bad()
print "before"
print ${[entry.value for entry in w2].len()}
print "after"
