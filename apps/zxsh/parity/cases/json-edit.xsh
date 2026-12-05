let original = json.decode("{\"items\":[{\"old\":1},4],\"present\":null}")?
let replaced = json.set(original, ["items", 0, "new"], true)?
let updated = json.set(value: replaced, path: ["items", 0, "old"], replacement: 2)?
let removed_field = json.remove(updated, ["items", 0, "old"])?
let removed_item = json.remove(value: removed_field, path: ["items", 1])?
print (json.encode(original)?)
print (json.encode(updated)?)
print (json.encode(removed_item)?)
assert json.remove(removed_item, [])? == null
assert json.set(original, [], 8)? == 8
let entries: Map[Str, Int] = map.empty()
let edited_map = json.set(entries.set("old", 1), ["new"], 2)?
print (json.encode(json.remove(edited_map, ["old"])?)?)
let bad = json.set(original, ["missing", "leaf"], 1)
if let Err(failure) = bad { print $failure.message } else { assert false }
let missing = json.remove(original, ["items", 1, "leaf"])
if let Err(failure) = missing { print $failure.message } else { assert false }
let out_of_range = json.set(original, ["items", 2], null)
if let Err(failure) = out_of_range { print $failure.message } else { assert false }
let invalid = json.remove(original, ["missing", -1])
if let Err(failure) = invalid { print $failure.message } else { assert false }
