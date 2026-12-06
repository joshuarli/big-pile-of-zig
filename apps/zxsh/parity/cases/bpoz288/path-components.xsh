for c in p"/a/b/../c/".components() { print $c }
for c in p"x/./y".components() { print $c }
for c in p"./x//y/.".components() { print $c }
for c in p".".components() { print $c }
for c in p"//a".components() { print $c }
print (p"/a/b".components().len()) (p"".components().len())
let parts = p"a/b".components()
print (parts[1].exists()?)
