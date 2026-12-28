let existing: Result[Int] = Err(error.failure("x"))
print ${existing ?? 7}
