use model as m
type Local = {name: Int}
let direct: m.Box[Int] = {value: 5, owner: {name: "module"}}
let value = m.Counts(value: [3, 7], owner: {name: "owner"})
print ${direct.value + value.value[1]}
print ${value.owner.name.upper()}
