pure identity(value) { value }
pure other(value) { value }
let spare = other
let first = identity
let flag = false
let chosen = if flag { first } else { spare }
print ${chosen(42)} ${chosen("x")}
let again = chosen
print ${again(1)}
