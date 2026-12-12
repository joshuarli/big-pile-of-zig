error Trouble = Broken(message: Str)
proc source() [] -> Result[Int, Trouble] { Ok(7) }
proc target() [error] -> Int { source()? }
print ${target()}
