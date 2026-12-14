use predicate as p
let missing = p.Failure.Missing(detail: "missing")
print (missing is p.Failure.Missing)
print (missing is p.NotFound)
