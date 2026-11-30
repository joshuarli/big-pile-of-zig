type Inner = {x: UInt}
type Outer = {nested: Inner}
var a: Outer = {nested: {x: 1}}
let input = {x: 2}
a.nested = input
print $a.nested.x
