type Reason = {message: Str}
type Location = {path: Path}
type Located = Union[Location, Reason]
type Metrics = Union[Map[Int], Reason]
pure describe(item: Located) -> Str {
  match item {
    found is Location => found.path.display(),
    error_value is Reason => error_value.message,
  }
}
pure count(item: Metrics) -> Int {
  match item {
    values is Map[Int] => values["x"],
    problem is Reason => 0,
  }
}
print describe(Reason("absent"))
print describe(Location(p"present"))
print count(Reason("missing"))
let values: Map[Int] = {x: 7}
print count(values)
