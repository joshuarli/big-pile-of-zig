p"d".mkdir()?
p"d/x.txt".write("1")?
cd (p"d") { for x in g"*.txt" { print $x } }
