let r: Result[Int] = with root = fs.open_root(p".")? { 5 }
print ${r?}
