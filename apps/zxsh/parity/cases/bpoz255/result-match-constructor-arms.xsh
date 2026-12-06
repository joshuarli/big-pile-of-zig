proc widen(text: Str) [io] -> Result[Bytes] {
  let value = match text.parse_int() { Ok(n) => Ok(bytes.from_text(f"{n * 2}")), Err(failure) => Err(failure) }
  value
}

let doubled = match "21".parse_int() { Ok(n) => Ok(n * 2), Err(failure) => Err(failure) }
let failed = match "x".parse_int() { Err(failure) => Err(failure), Ok(n) => Ok(n * 2) }
let blocks = match "4".parse_int() {
  Ok(n) => {
    let squared = n * n
    Ok(squared)
  }
  Err(failure) => { Err(failure) }
}
let first: Result[Int] = doubled
let second: Result[Int] = failed
let third: Result[Int] = blocks
if let Ok(value) = first { print $value }
if let Err(failure) = second { print "second failed" }
if let Ok(value) = third { print $value }
if let Ok(wide) = widen("8") { print ${wide.len()} }
if let Err(failure) = widen("nope") { print "widen failed" }
