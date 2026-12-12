proc source() [] -> Result[Int, Str] { Err("bad") }
proc target() [error] -> Result[Int] { Ok(source()?) }
