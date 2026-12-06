proc check(n: Int) [error] {
  if n > 1 { fail "too big" }
}
let top = [1, 2] |> par-map(jobs: 2) { |n|
  check(n)?
  n
}
print ${top.len()}
