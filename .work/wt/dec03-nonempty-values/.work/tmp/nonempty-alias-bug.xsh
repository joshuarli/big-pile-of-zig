pure length(values) { values.len() }
var changed: NonEmpty[Int] = [4]
changed = [5, 6]
changed[0] = 7
type Many = NonEmpty[Int]
let aliased: Many = changed
print $length(aliased)
