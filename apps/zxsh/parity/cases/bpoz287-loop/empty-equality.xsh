assert [] == []
assert [@[], @[]] == []
let same = [] == []
let different = [] != []
assert same
assert !different
print "empty equality"
