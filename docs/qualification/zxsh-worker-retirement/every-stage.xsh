let tasks = p"/proc/self/task"
let before = fs.children(tasks)? |> map { |entry| entry.path.display() } |> collect()
for round in range(400) {
  let settled = range(8) |> par-map(jobs: 4, settle: true) { |i| 10 / (i % 3) }
  assert settled.len() == 8
  let after = fs.children(tasks)? |> map { |entry| entry.path.display() } |> collect()
  if after.len() != before.len() {
    let later = fs.children(tasks)? |> map { |entry| entry.path.display() } |> collect()
    assert false, f"round {round}: before {before.join(",")}, after {after.join(",")}, later {later.join(",")}"
  }
}
