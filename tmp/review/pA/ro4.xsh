type Parsed = {code: List[Int], at: Int}
let start: Parsed = {code: [7], at: 4}
pure reset(state, v) { {...state, at: v} }
print ${reset(start, 9).at}
print ${reset(start, "x").at}
