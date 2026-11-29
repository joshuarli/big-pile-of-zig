type Inner = {y: UInt}
type R = {x: Inner}
var r: R = {x: {y: 1}}
r = {x: {y: -1}}
print "ok"
