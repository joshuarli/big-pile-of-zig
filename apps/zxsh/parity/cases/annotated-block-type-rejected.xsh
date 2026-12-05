let value: Str = { 5 }
let nested: Str = { { 7 } }
let statement_only: Str = { let marker = 0 }
pure accept(value: Str) -> Str { value }
print accept({ { 9 } })
