proc bad() -> Result[Int] { let v = 42 ?? { fail f"bad: {.message}" }; Ok(v) }
