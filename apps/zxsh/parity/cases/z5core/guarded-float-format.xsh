type Rate = {value: Float?}
let r: Rate = {value: 21.44}
let n: Rate = {value: null}
let a = r.value?.format(precision: 1)
let b = n.value?.format(precision: 1)
let c = 3.14159.format(precision: 2)
print "${a ?? "-"} ${b ?? "-"} $c"
assert r.value?.format(precision: 1) == "21.4"
