type Object = Map[Str, Any]
let document: Object = {packages: [{name: "foo", source: "up", versions: [{version: "1"}]}, {name: "empty", versions: []}]}
var value: Any = null
value = if false { {data: {r0: null}, errors: ["bad"]} } else { {data: {r0: document}} }
print (codec.encode("json", value)?)
