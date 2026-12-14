proc fuzz_main() [] -> Result[List[Str]] {
  try {
    var out: List[Str] = []
    let nulls: List[Str?] = match -4 { 4 => [], 3 => ctx "label" { ["c"] }, else => [null] }
    let mixed: List[Str?] = if nulls.len() == 1 { ["c"] } else { ["c", null] }
    let empty: List[Str] = ctx "label" { [] }
    let appended: List[Bool] = [true, false] + []
    let braced: List[Int?] = { [86549, null] }
    out += [f"{nulls.len()}", f"{mixed.len()}", f"{empty.len()}", f"{appended.len()}", f"{braced.len()}"]
    out
  }
}
for line in fuzz_main()? { print ${line} }
