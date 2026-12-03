pure compare(x: Int) -> Result[Unit, AssertionError] { test.eq(x, 1) }
let r = compare(0)
if let Err(.Failed {message: text}) = r { print $text }
