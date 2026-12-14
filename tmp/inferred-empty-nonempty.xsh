type Input = {items: NonEmpty[Int]}
pure clear(input) { {...input, items: []} }
print "before"
let input: Input = {items: [1]}
let _ = clear(input)
