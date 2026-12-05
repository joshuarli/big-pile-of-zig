proc fails() -> Result[Int] {
  Err(error.failure("boom"))
}

proc captured() -> Int {
  errdefer { print "outside try" }
  let caught = try {
    errdefer { print "inside try" }
    fails()?
  }
  caught ?? { |_| 0 }
}

print captured()
