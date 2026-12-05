proc first_failure() [process] -> Str {
  let good = run.status true
  let bad = run.status false
  if !good.ok { return "good failed" }
  guard bad else { return "bad failed" }
  "none"
}
print ${first_failure()}
