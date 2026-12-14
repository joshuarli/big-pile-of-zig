let xs = [1, 2, 3]
if let [a, b, ..rest] = xs { print $a $b ${rest.len()} }
