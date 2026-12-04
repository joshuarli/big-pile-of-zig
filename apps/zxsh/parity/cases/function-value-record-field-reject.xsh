pure inc(value: Int) -> Int { value + 1 }
let r = {copy: inc}
print r.copy(2)
