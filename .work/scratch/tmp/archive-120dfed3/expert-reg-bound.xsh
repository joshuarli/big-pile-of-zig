for pattern in [r"(?u)\b{start}", r"(?u)\b{end}", r"(?u)\b{start-half}", r"(?u)\b{end-half}", r"(?u)\B", r"(?u)\b", r"(?u)\<", r"(?u)\>"] {
  let re = regex.compile(pattern)?
  print (json.encode([found.start for found in re.find(" Ŕ²x_◌́a é!")])?)
}
