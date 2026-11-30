var a = [1, 2]
var index = 0
a[index] += if true { index = 1; a = [10, 20]; 3 } else { 0 }
print ${a[0]} ${a[1]}
