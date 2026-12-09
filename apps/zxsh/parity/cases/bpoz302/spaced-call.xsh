pure sum(left: Int, right: Int) -> Int { left + right }
let total = sum (1, 2)
print $total
let text = "abc"
let size = text.byte_len ()
print $size
print (sum (3, 4))
let nested = [sum (5, 6)]
print "${nested.len()} ${nested[0]}"
