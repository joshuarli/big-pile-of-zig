proc f() -> Int { var seen = set.empty(); for i in [1,2] { if i not in seen { seen = seen.add(i) } }; seen.len() }
print ${f()}
