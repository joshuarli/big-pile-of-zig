var events = ""
var first = true
stream values(value) {
  defer { events += "c" }
  events += "p"
  yield value
  events += "p"
  yield value
}
proc jobs() -> Result[Int] {
  first = false
  events += "j"
  1
}
proc collect_sum(value) {
  values(value) |> reduce-by(sum: first, jobs: jobs()?) { |item| {key: "all", value: item} }
}
assert (collect_sum(6)?.get("all") ?? 0) == 12
assert events == "jppc"
assert first == false
