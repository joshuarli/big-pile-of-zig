type Inner = {y: UInt}
type Outer = {x: Inner}
let v = {y: -1}
let r: Outer = {x: v}
