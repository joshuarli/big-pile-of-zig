pure sel(value) { if value != null { value.x } else { 0 } }
let v = {x: "s"}
print ${sel(v)}
print "after"
