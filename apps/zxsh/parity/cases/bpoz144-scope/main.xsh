use model as m
type Owner = {name: Int}
type Count = m.Box[Int]
let value = Count(value: 7, owner: {name: "owner"})
print $value.owner.name $value.value
