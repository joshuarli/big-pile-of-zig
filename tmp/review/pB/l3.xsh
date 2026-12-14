let xs: List[Int] = []
if let [..rest] = xs { print ${rest.len()} } else { print "no" }
