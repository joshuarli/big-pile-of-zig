let existing: Result[Int, Str] = Err("x")
print ${existing ?? { |problem| if problem == "x" { 8 } else { 9 } }}
