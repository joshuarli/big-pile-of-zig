let parsed = regex.compile(r"(?P<n>x)(?P=n)")
if let Ok(re) = parsed { print ${re.matches("A")} ${re.matches("aab")} ${re.matches("éx")} } else { print rejected }
