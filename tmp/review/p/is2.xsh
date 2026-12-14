enum Level { Info, Fault(Str) }
let l: Level = Fault("x")
print (l is Fault("x"))
print (l is Fault("y"))
print (l is Info)
