pure replace(value: Result[Int, Error]) -> Int {
  var result = value
  if let Err(failure) = result { result = Err(failure) }
  result ?? 0
}
print (replace(Ok(3)))
print (replace(Err(error.failure("bad"))))
