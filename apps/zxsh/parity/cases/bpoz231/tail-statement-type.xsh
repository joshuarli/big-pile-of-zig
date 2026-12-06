proc printed() -> Int { print "x" }
proc ran() -> Int { run true }
proc result_printed() -> Result[Int] { print "x" }
proc typed_printed() -> Result[Str, Error] { print "x" }
proc optional_printed() -> Int? { print "x" }
proc listed() -> List[Int] {
  print "x"
}
proc terminated() -> Str { print "x"; }
proc spaced() -> Int { print "x" ; }
proc bound() -> Int {
  var x = 1
  x = 2
}
proc looped() -> Int { for i in [1] { print "a" } }
proc asserted() -> Int { assert true }
pure empty() -> Int { }
proc any_printed() -> Any { print "x" }
