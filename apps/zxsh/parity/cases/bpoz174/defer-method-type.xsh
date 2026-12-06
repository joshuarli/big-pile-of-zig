let s = "abc"
{
  defer s.byte_len()
  print "in"
}
print "after"
