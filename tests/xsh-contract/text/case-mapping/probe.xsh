proc show(name: Str, text: Str) {
  let lower = text.lower()
  let upper = text.upper()
  print f"{name}.lower={lower}"
  print f"{name}.upper={upper}"
}

show("ascii", "HeLLo")
show("sharp-s", "Straße ß")
show("dotted-i", "İ I")
show("sigma", "ΟΣ ΑΣ ΟΣΑ")
show("ligature", "ﬃ ﬁ")
