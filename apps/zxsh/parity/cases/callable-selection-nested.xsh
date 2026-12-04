pure one(value) { [value] }
pure two(value) { [value, value] }
pure three(value) { [value, value, value] }
let a = one
let b = two
let c = three
let yes = true
let no = false
let inner = if no { a } else { b }
let outer = if yes { inner } else { c }
let other = if no { inner } else { c }
let first = if yes { a } else { inner }
let copied = outer
print ${inner(1).len()} ${outer(1).len()} ${other("x").len()} ${first(1).len()} ${copied("y").len()}
proc pick(flag) {
  let local = if flag { inner } else { c }
  local(5).len()
}
print ${pick(true)?} ${pick(false)?}
