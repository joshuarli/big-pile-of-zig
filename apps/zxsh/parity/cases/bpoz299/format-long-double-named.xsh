let formatted = system.format_long_double("2", "g", precision: 3, alternate: true)?
print (formatted.text)
let alternate = false
let plain = system.format_long_double("2", "g", precision: null, alternate:)?
print (plain.text)
