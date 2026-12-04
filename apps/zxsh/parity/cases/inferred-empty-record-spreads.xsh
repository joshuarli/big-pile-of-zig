type Parsed = {code: List[Int], at: Int}
pure same(value) { value }
pure show(value: Parsed) -> Int { value.at }
pure width(state) { let cleared = same({...state, code: []}); show(cleared) }
pure reset(state: Parsed) -> Parsed { same({...state, code: []}) }
pure branch(state, depth: Int) -> Parsed {
  var st = {...state, code: []}
  if depth > 0 { let inner = alt(st, depth - 1) }
  loop {
    break when st.at >= 3
    st = {...st, at: st.at + 1}
  }
  st
}
pure alt(state: Parsed, depth: Int) -> Parsed { branch(state, depth) }
let start: Parsed = {code: [7], at: 0}
assert width(start) == 0
assert reset(start).code.len() == 0
assert alt(start, 2).at == 3
assert alt(start, 2).code.len() == 0
assert start.code.len() == 1
