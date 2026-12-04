pure first(value) { value }
pure second(value) { value }
let selected = if 1 { (first) } else { (second) }
print ${selected(3)}
