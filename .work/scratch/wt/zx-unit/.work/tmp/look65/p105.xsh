let parsed = regex.compile(r"(?<=(?=x)*)x")
if let Ok(re) = parsed { print ${re.matches("A")} ${re.matches("aab")} ${re.matches("éx")} } else { print rejected }
