pure second(value) -> Int { first(value) }
pure first(value) -> Int { second("wrong") + value }
let answer = first(1)
