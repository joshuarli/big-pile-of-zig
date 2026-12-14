pure label(value: Str) -> Str { "cached " + value }

proc counted(value: Int) [io] -> Result[Int, Str] {
  print "called", $value
  Err("rejected")
}

proc depth(value: Int) -> Result[Int] {
  if value == 0 { return 0 }
  let previous = utils.cache(depth, [value - 1]).require(Result[Int])?
  previous? + 1
}

print utils.cache(label, ["value"]).require(Str)?
print utils.cache(label, ["value"]).require(Str)?
let first = utils.cache(counted, [7]).require(Result[Int, Str])?
let second = utils.cache(counted, [7]).require(Result[Int, Str])?
if let Err(message) = first { print $message }
if let Err(message) = second { print $message }
let result = utils.cache(depth, [160]).require(Result[Int])?
let number = result?
print $number
