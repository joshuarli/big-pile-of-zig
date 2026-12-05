let words = ["(" for _ in range(20001)]
let paths = [fp"{word}" for word in words]
let again = [p.bytes() as Path for p in paths]
assert again.len() == 20001
assert again[-1].bytes() == b"("
