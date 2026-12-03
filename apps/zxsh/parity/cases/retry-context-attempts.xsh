proc attempt() [error] -> Result[Int] { fail "broken" }
var count = 0
let result = retry [0ms, 0ms] {
  count += 1
  ctx f"phase {count}" { attempt()? }
}
print $count
result?
