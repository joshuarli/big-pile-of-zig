# A `Status` tells one child from another, so only copies of one status are equal.
let first = run.status /bin/true
let second = run.status /bin/true
let copy = first
print f"{first == copy} {first == second} {first != second} {[first] == [copy]} {[first] == [second]}"
print f"{first in [second, copy]} {first in [second]} { {s: first} == {s: copy} } { {s: first} == {s: second} }"
let waited = wait (spawn run /bin/true ?) ?
let again = wait (spawn run /bin/true ?) ?
print f"{waited == waited} {waited == again} {waited == first}"
let failed = run.status /bin/false
print f"{failed == first} {failed == run.status /bin/false}"
let missing = run.status /no/such/program
let other = run.status /no/such/program
let third = run.status /no/such/other
print f"{missing == other} {missing == third}"
let both = [first, first] |> par-map(jobs: 2) { |status| status }
print f"{both[0] == first} {both[0] == both[1]}"
