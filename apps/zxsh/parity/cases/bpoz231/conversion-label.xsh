proc g() -> Result[Int] { Ok(1) }
let a: Any = 1
let o: Int? = 1
let path_text = p"a" as Str
let any_text = a as Str
let optional_text = o as Str
let same_text = "a" as Str
let int_path = 1 as Path
let same_path = p"a" as Path
let any_path = a as Path
let result_text = g() as Str
let optional_path = o as Path
