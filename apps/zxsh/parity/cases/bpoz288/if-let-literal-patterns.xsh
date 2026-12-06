let maybe: Int? = 3
let none: Int? = null
for value in [maybe, none] {
  if let 3 = value {
    print "three"
  } else {
    print "other"
  }
}
let word = "x"
if let "x" = word { print "is x" }
if let 2.5 = 2.5 { print "float" }
