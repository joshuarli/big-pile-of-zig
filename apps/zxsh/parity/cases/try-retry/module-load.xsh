type Labeler = module { export pure label(value: Str) -> Str }
type Missing = module { export pure absent(value: Str) -> Str }
p"helper.xsh".write("##! A dynamic module.\n## Render a label.\nexport pure label(value: Str) -> Str { value }\n")
let loaded: Result[Int] = try {
  let m = module.load(p"helper.xsh")?.require(Labeler)?
  print ${m.label("loaded")}
  1
}
print ${loaded?}
let absent: Result[Int] = try { let m = module.load(p"absent.xsh")?.require(Labeler)?; 2 }
match absent {
  Ok(value) => print f"absent ok {value}"
  Err(error) => print f"absent {error.message}"
}
let mismatch: Result[Int] = try { let m = module.load(p"helper.xsh")?.require(Missing)?; 3 }
match mismatch {
  Ok(value) => print f"mismatch ok {value}"
  Err(error) => print f"mismatch {error.message}"
}
