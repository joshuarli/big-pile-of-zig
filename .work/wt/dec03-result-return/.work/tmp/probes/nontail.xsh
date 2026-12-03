proc f() [error] -> Result[Int] { 1 }
let x = if true { f() } else { 0 }
