let result = within 5s { collect { yield 4 } }
print (result == Ok([4]))
