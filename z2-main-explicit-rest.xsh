proc main(first, ...rest: List[Str]) {
  print (first) rest.join(",")
}
main("fixed", @args)?
exit 0
