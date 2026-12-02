error Failure = Missing
pure replace(value, replacement) { var local = value; local = replacement; local }
let incompatible: Result[Int, Failure] = replace(Ok(1), Ok(2))
