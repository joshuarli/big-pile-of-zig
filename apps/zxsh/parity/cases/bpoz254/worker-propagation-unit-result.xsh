proc check(n: Int) [error] {
  if n > 1 { fail "too big" }
}
proc work(limit: Int) [error] {
  let results = [1, limit] |> par-map(jobs: 2) { |n|
    check(n)?
    n * 2
  }
  print ${results.len()}
}
work(1)
let caught = work(5) is Err(_)
print ${caught}
let top = [1, 2] |> par-map(jobs: 2) { |n|
  check(n - 1)?
  n
}
print ${top.len()}
