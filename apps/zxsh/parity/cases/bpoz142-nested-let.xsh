type Inner = {y: UInt}
type R = {x: Inner}
let r: R = {x: {y: -1}}
print "ok"
