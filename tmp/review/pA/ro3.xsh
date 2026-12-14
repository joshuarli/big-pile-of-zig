type Parsed = {code: List[Int], at: Int}
let start: Parsed = {code: [7], at: 4}
pure reset(state) { {...state, extra: 1} }
print ${reset(start).extra}
