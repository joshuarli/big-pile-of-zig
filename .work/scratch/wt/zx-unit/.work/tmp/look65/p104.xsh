let parsed = regex.compile(r"(?<=(?:ab|cd){2})x")
if let Ok(re) = parsed { print ${re.matches("A")} ${re.matches("aab")} ${re.matches("éx")} } else { print rejected }
