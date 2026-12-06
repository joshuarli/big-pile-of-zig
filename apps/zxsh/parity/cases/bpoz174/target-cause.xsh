error Wrapper = Failed
error Cause = Inner(id: Int)
type Bundle = {attached: Result[Unit, Wrapper], count: Int}
proc wrapper() [error] -> Result[Bundle] {
  Bundle(Err(.Failed("outer"), cause: Cause.Inner(id: 1)), 5)
}
let bundle = wrapper()?
print (bundle.count)
match bundle.attached {
  Err(failure) => print (failure.message)
  Ok(_) => print "unexpected"
}
