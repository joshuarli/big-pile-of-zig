var a = {x: 1, y: 2}
a.x += if true { a = {x: 10, y: 20}; 3 } else { 0 }
print $a.x $a.y
