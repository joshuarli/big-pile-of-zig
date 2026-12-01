let missing = collect {}
let wrong: List[Int] = collect { yield "text" }
let invalid: List[Int] = collect { yield @1 }
