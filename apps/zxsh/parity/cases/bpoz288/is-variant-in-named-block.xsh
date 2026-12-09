error PredicateError = Missing : NotFound | Broken : InvalidData
let failures: List[PredicateError] = [.Missing("missing"), .Broken("x")]
if failures |> any { |failure| failure is .Missing } {
  print "any missing"
}
let count = failures |> where { |failure| failure is .Broken } |> count()
print $count
