proc takes_int(value: Int) { print $value }
let result: Result[Any, Error] = retry [] { assert true; 1 }
takes_int(result?)
