proc source() [io] -> Str { print "read"; return "ok" }
let part = 9
if let f"{part}" as whole = source() { print $part $whole }
print $part
