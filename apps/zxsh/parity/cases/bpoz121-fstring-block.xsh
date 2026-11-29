let name = "world"
let block: Str = f"""
  hello {name}
  count {1 + 2}
  """
print ${block}
print ${f"""inline {{ok}} {name}"""}
