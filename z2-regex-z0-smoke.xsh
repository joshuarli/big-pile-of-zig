pure triple(n: Int) -> Int {
  return n * 3
}
run true
let rows = "{\"answer\":42}" |> json.lines()
let answer = json.get(rows[0], ["answer"])?
assert answer == 42
assert rx"^(a)?(b)$".captures("b") == ["b", "", "b"]
print "gate Z0: PASS; exported zxsh checked verified and ran a script" ${triple(14)}
