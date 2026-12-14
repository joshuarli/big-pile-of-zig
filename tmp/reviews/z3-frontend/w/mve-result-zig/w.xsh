proc g() -> Result[Int] { Ok(1) }
let v = match g() { Ok(x) => x }
