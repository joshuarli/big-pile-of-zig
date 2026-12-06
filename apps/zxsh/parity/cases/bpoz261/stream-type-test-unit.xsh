let none: Any = 1
print (none is Stream[Unit])
print (none is Stream[Stream[Int]])
let items: Any = [1]
print (items is Stream[Unit])
print (none is Stream[Missing])
