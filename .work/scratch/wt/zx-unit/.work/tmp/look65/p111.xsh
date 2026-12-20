let parsed = regex.compile(r"(?P=n)(?P<n>x)")
if let Ok(re) = parsed { print ${re.matches("A")} ${re.matches("aab")} ${re.matches("éx")} } else { print rejected }
