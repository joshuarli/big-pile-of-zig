pure reject(value: Str) -> Result[Str, Str] { Err(value) }
pure accept(value: Str) -> Result[Str, Str] { Ok(value) }
proc page(items) { reject(items[0])? }
assert page(["declined"]) is Err("declined")
assert !(page(["declined"]) is Err("other"))
assert !(accept("declined") is Err("declined"))
pure integer(value: Int) -> Result[Int, Str] { Ok(value) }
pure failure() -> Result[Int, Str] { Err("one") }
assert integer(1) is Ok(1)
assert !(integer(2) is Ok(1))
assert !(failure() is Ok(1))
