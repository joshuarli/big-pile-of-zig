let table: Map[Int] = {["x"]: 1}
proc lookup(key: Str) -> Result[Int] {
  let found = try { table.get(key)? }
  match found {
    Ok(value) => print f"found {value}"
    Err(error) => print f"missing {error.message}"
  }
  let parsed = try {
    let left = "4".parse_int()?
    let right = key.parse_int()?
    left + right
  }
  print ${parsed is Err(_)}
  Ok(table.get("x")?)
}
print ${lookup("x")?}
print ${lookup("y")?}
let items = [1, 2]
let item = try { items.get(5)? }
match item {
  Ok(value) => print f"item {value}"
  Err(error) => print f"no item: {error.message}"
}
