proc parsed() [error] -> Result[Int] { Ok("bad".parse_int()?) }
let returned = parsed()
returned?
