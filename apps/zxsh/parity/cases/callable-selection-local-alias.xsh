pure increment(value: Int) -> Int { value + 1 }
pure decrement(value: Int) -> Int { value - 1 }
let up = increment
let down = decrement
let flag = false
let selected = if flag { up } else { down }
print ${selected(value: 3)}
