let s = "a,b,c,d"
print ${s.split(",").len()}
print ${s.split(",", 2).len()}
let parts = s.split(",", 2)
print ${parts[1]}
var sep = ","
let p2 = s.split(sep)
print ${p2.len()}
