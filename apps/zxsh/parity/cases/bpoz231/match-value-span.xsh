enum C { A, B }
proc g() -> Result[Int] { Ok(1) }
pure scalar_tail(x: Int) -> Int { match x { 1 => 10 } }
pure enum_tail(c: C) -> Int { match c { A => 1 } }
proc result_tail() -> Int { match g() { Ok(x) => x } }
pure branch_tail(x: Int, b: Bool) -> Int {
  if b {
    match x { 1 => 10 }
  } else { 2 }
}
pure enum_branch_tail(c: C, b: Bool) -> Int {
  if b {
    match c { A => 1 }
  } else { 2 }
}
pure enum_bound(c: C) -> Int {
  let v = match c { A => 1 }
  v
}
pure returned(x: Int) -> Int { return match x { 1 => 10 } }
let c: C = A
let x = 2
print ${match x { 1 => 10 }}
print ${match c { A => 1 }}
let scalar = match x { 1 => 10 }
let enumerated = match c { A => 1 }
let result = match g() { Ok(v) => v }
let failed: Int = match g() { Err(e) => 1 }
let grouped = (match c { A => 1 })
