use model as m
type B = m.Box[Int]
let x = B(value: 1, owner: {name: "ok"})
print $x.owner.name
