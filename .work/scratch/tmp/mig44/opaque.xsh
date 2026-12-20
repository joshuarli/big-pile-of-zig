type Name = {name: Str}
let value = record.require({name: "demo"}, # here
 {name: "Str"})?
