# A declared Set[Path] constant reads its string literals as paths.
const known_paths: Set[Path] = set.from(["b/c", "a"])
print (p"a" in known_paths)
print (p"b" in known_paths)
print (known_paths.len())
