use predicate as p
let ready = p.Ready
print (ready is p.Ready)
print (p.Payload(7) is p.Payload(7))
let nested = Ok(p.Ready)
print (nested is Ok(p.Ready))
print (p.dynamic_choice() is p.Choice)
