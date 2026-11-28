let a = 17
let b = -5
print ${a + b} ${a - b} ${a * b} ${a / b} ${a % b}
print ${-7 / 2} ${-7 % 2} ${7 / -2} ${7 % -2}
print ${(a + b) * 2} ${a + b * 2} ${a - (b - 1)}
let top = 9223372036854775807
print ${top} ${-top - 1}
var n = 1
n += 4
n *= 3
n -= 2
n /= 2
n %= 4
print $n
print ${top + 1}
