let target = p"note.txt"
target.write("hello")
print (target.read_text()?)
print (target.exists()?)
target.write_atomic("again")
print (target.read_text()?)
