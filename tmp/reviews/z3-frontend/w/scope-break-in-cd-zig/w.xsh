for i in [1, 2] {
  cd (p"/") { if i == 1 { continue }
 print $i }
}
print ${fs.cwd()?.display() == p"/".display()}
