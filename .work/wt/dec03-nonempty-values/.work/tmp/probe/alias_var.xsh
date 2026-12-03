pure length(values) { values.len() }
var source: NonEmpty[Int] = [1]
type Many = NonEmpty[Int]
let value: Many = source
print $length(value)
