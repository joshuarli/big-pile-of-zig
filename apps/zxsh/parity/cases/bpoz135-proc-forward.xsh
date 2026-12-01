proc first(value) { second(value)? }
proc second(value) [] -> Result[Int] { let _ = value; 9 }
print ${first("word")?}
