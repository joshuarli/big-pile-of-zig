pure checked() -> Result[Int, AssertionError] { assert true; 7 }
assert checked()? == 7
print "done"
