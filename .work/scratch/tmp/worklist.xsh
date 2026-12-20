let work = ["slow", "fast"].to_queue()
var seen: List[Str] = []
for name in work |> par-map(jobs: 2) { |name|
  if name == "slow" { time.sleep(300ms) }
  name
} {
  seen += [name]
  if name == "fast" { work.push("new") }
}
print (seen.join(","))
assert seen == ["fast", "new", "slow"]
