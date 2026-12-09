pure first(value) -> Int { second("wrong") + value }
pure second(value) -> Int { first(value) }
let answer = first(1)
