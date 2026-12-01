proc label(text: Str) [io] -> Str {
  print $text
  text
}
let cases = [
  {arguments: [], output: label("empty")},
  {arguments: ["repo"], output: label("nonempty")},
  {arguments: [], output: label("last")},
]
for {arguments, output} in cases {
  if output == "nonempty" { print ${arguments[0]} }
}
let inner = [[[]], [[3]]]
print ${inner[1][0][0]}
let typed: List[List[Int]] = [[], [1]]
print ${typed[0].len()}
var mutable = [[], [1]]
print ${mutable[1].len()}
let clean = [[1], [2]]
print ${clean[1].len()}
