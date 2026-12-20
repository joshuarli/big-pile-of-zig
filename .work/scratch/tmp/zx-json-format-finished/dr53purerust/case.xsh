pure foo(x: Int) -> Int { x }
let row = {a: foo}
for key in ["a"] { let x = row[key] }
