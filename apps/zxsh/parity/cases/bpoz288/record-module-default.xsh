use config as c
let name = "caller"
let built = c.Config()
let raw: Record = {name: "input"}
let checked = raw.require(c.Config)?
print $built.name $checked.name
