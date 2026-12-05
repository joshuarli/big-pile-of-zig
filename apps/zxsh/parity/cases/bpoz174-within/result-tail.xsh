let result: Result[Result[Int]] = within 2s { Ok(4) }
print (result == Ok(Ok(4)))
