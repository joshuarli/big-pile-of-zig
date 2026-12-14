var xs = [1, 2, 3]
if let [a, ..rest] = xs { xs = [9]; print ${rest.len()} $a }
