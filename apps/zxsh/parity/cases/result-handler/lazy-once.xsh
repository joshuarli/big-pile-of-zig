var calls = 0
proc source(flag: Bool) -> Result[Str] {
  calls += 1
  if flag { return "ok" }
  fail "bad"
}
proc show(value: Str) -> Str { print "handler"; value }
let a = source(true) ?? { |problem| show(problem.message) }
let b = source(false) ?? { |problem| show(problem.message) }
print $a $b $calls
