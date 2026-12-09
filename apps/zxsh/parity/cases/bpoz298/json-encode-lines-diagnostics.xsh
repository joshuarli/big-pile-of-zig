let empty: List[Int] = []
print f"[{json.encode_lines(empty)?}]"
let scalar: Any = json.decode("3")?
let failed = json.encode_lines(scalar)?
let text: Str = json.encode_lines("x")?
pure p() -> Str { json.write(p"x", 1) ?? "" }
proc q() -> Unit { json.write(p"x", p"y")? }
let r: Int = json.read(p"x")?
