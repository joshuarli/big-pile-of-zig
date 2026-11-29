print "initialized"
cli main(name: Str, count: Int = 3, verbose: Bool = false) {
  print $name $count $verbose
}
