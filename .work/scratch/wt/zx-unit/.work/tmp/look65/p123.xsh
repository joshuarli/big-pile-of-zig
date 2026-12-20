let parsed = regex.compile(r"(?<!\S)--prerelease\b")
if let Ok(re) = parsed { print ${re.matches("A")} ${re.matches("aab")} ${re.matches("éx")} } else { print rejected }
