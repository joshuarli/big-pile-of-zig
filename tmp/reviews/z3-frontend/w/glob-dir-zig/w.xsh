p"d".mkdir()?
p"d/x.txt".write("1")?
for x in g"d/*.txt" { print $x }
