type Alias = Str
type Name = {name: Alias}
let value = record.require({name: "demo"}, {name: "Str"})
