error SourceFailure = Missing(source: Str) : NotFound
proc source() [error] -> Result[Str, SourceFailure] { Err(.Missing(source: "text")) }
let actual = try {
  defer { print "failed cleanup" }
  for character in source() {
    print $character
  }
}
if let Err(.Missing {source: value}) = actual {
  print $value
} else {
  print "wrong"
}
let collected = try { [character for character in source()] }
if let Err(.Missing {source: value}) = collected {
  print $value
} else {
  print "wrong"
}
let recovered = try {
  defer { print "outer cleanup" }
  for character in Ok("éx") {
    defer { print f"cleanup:{character}" }
    print $character
  }
  17
}
assert recovered? == 17
pure guarded(input: Result[Str, SourceFailure]) -> Result[List[Str], SourceFailure] {
  try { [character for character in input] }
}
assert guarded(Ok("é"))? == ["é"]
