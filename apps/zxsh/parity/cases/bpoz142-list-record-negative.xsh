type Inner = {y: UInt}
type Outer = {x: List[Inner]}
let r: Outer = {x: [{y: -1}]}
