let tasks = p"/proc/self/task"
let first = range(8) |> par-map(jobs: 4) { |i| i } |> count()
assert first == 8
let after_one = fs.children(tasks)? |> count()
for _ in range(100) {
  let settled = range(8) |> par-map(jobs: 4, settle: true) { |i| 10 / (i % 3) }
  assert settled.len() == 8
}
let after_many = fs.children(tasks)? |> count()
assert after_many == after_one, f"{after_one} threads after one stage, {after_many} after 101"
