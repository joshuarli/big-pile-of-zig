var a = [1, 2]
a[0] += if true { a = [10, 20]; 3 } else { 0 }
print ${a[0]} ${a[1]}
