let n = 7
let w = "héllo"
print f"[{n:>4}] [{n:<4}] [{n:04}] [{-7:04}] [{w:>7}] [{w:<2}] [{"ab".byte_slice(0, length: 1)}] [{n:>1}]"
let words = ["a", "bb"]
print f"[{words.join(","):>6}] [{n + 1:<3}]"
