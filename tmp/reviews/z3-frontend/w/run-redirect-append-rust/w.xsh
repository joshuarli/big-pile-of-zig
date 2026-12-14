run echo a > o.txt
run echo b >> o.txt
print ${p"o.txt".read_text()?}
