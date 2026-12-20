let parsed = regex.compile(r"(?<=a{2,2})b")
if let Ok(re) = parsed { print ${re.matches("A")} ${re.matches("aab")} ${re.matches("éx")} } else { print rejected }
