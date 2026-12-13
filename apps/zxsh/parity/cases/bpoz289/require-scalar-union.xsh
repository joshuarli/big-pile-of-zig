let raw_number: Any = 7
let raw_text: Any = "hello"
let raw_flag: Any = false
let number = raw_number.require(Union[Str, Int])?
let text = raw_text.require(Union[Str, Int])?
assert number is Int
assert text is Str
if let Err(problem) = raw_flag.require(Union[Str, Int]) {
  print ${problem.message}
}
