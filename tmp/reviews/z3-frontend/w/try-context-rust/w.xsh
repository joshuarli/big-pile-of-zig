pure f() -> Int { let x = g()?; 1 }
pure g() -> Result[Int] { Ok(1) }
