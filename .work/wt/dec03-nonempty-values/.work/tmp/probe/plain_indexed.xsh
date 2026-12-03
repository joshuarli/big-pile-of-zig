pure length(values) { values.len() }
var source: NonEmpty[Int] = [1]
source[0] = 2
let value: NonEmpty[Int] = source
print $length(value)
