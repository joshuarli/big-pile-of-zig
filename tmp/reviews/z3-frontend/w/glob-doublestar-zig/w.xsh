p"d".mkdir()?
p"d/e".mkdir()?
p"d/e/x.txt".write("1")?
for x in g"**/*.txt" { print $x }
