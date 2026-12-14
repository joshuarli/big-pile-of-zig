p".hid".mkdir()?
p".hid/x.txt".write("1")?
for x in g"*/*.txt" { print $x }
