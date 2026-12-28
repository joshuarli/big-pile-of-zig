type Entry = {labels: List[Str], result: Result[Int]}
type Pair = {left: Int, right: Int}
pure describe(entries: List[Entry]) -> Str {
  match entries {
    [{labels: ["build", target], result: Ok(count)}, ..rest] => f"{target}:{count}:{rest.len()}"
    else => "other"
  }
}
assert describe([{labels: ["build", "kernel"], result: Ok(7)}]) == "kernel:7:0"
assert describe([{labels: ["clean", "kernel"], result: Ok(7)}]) == "other"
assert describe([{labels: ["build"], result: Ok(7)}]) == "other"
assert describe([]) == "other"
let rows: List[Pair] = [{left: 4, right: 8}]
let selection = if let [{left: value}] = rows { value } else { 0 }
assert selection == 4
assert rows is [{right: 8}]
print "record patterns"
