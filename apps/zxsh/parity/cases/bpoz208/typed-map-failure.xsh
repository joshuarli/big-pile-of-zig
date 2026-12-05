pure bad() -> Result[Map[Int], Str] { Err("broken") }
for {key, value} in bad() { print $key $value }
