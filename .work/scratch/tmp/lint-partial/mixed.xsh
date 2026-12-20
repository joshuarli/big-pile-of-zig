proc main() {
  let unused = 1
  print ${f()}
}
pure f() -> Int { 1 }
main()
