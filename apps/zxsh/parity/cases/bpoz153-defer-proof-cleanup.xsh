var value: Str? = "ready"
let available = value != null
guard available else { exit 1 }
{
  defer { print "cleanup" }
}
print "after"
