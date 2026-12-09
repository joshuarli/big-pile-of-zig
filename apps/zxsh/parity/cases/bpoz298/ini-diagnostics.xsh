let opaque: Any = json.decode("{}")?
print (ini.encode(opaque)?)
print (ini.encode([1])?)
print (ini.encode("s")?)
ini.write(p"x.ini", 1)?
let record: Record = opaque
let count: Int = opaque
