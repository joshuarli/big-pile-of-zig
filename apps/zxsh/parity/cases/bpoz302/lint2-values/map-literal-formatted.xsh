type Identifier = Int

var values: Map[Identifier, Str] = {[20]: "twenty", [3]: "three"}
let comprehension = {[key + 1]: value for {key, value} in {[1]: 2}}
print values.len()
