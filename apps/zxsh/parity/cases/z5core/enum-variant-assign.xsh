enum Mode { Hybrid, Logical, Physical }
var walk: Mode = if false { .Physical } else { .Hybrid }
walk = .Logical
print (walk == .Logical)
for option in ["--physical", "-L"] {
  if option.byte_len() > 2 and "--physical".starts_with(option) { walk = .Physical } else if option == "-L" { walk = .Logical }
  print (walk == .Physical)
}
if true { walk = .Hybrid } else { walk = .Physical }
print (walk == .Hybrid)
