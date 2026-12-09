let v = json.decode("{}")?.require(Map[Str, Nope])?
print (v.len())
