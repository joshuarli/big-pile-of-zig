use aliases
pure wrapper(value) { {value, number: aliases.shared(left: 9)} }
let answer = wrapper("ready")
print $answer.value $answer.number
print ${aliases.shared(right: 8)} ${aliases.shared()}
let concrete = aliases.shared
print ${concrete(right: 7)}
