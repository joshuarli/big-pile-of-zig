let v: Map[Str, Str] = json.decode("{}")?.require(Map[Str, Int])?
print (v.len())
