let n = "x".parse_int() ?? { |_|
  print "top"
  exit 3
}
print ${n}
