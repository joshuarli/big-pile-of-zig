proc command(succeed: Bool) {
  if succeed { run true } else { run false }
  print "after command"
}

proc value(succeed: Bool) {
  if succeed { run true } else { run false }
  7
}

print (command(true) is Ok(_))
print (command(false) is Err(_))
match value(true) {
  Ok(number) => print $number
  Err(_) => print "unreachable"
}
print (value(false) is Err(_))
