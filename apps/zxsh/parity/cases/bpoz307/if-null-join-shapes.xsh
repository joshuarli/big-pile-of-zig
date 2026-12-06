let n = 1
let q = if n > 0 { null } else { {a: 1} }
print (q?.a ?? 0)
let q2 = if n < 0 { null } else { {a: 1} }
print (q2?.a ?? 0)
let w = if n > 0 { null } else { null }
print (w == null)
let l = if n > 0 { [{a: 1}] } else { null }
print (l?.len() ?? 0)
let opt: Int? = null
let o2 = if n > 0 { opt } else { null }
print (o2 ?? 7)
