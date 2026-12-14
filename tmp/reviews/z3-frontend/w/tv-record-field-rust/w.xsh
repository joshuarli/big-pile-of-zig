enum Color { Red, Green }
type R = {c: Color}
let r: R = {c: .Green}
print ${r.c == Green}
