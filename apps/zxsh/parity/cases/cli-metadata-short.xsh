cli main(verbose: Bool = false, quiet: Bool = false, count: Int = 1) with {parameters: {verbose: {form: "-v"}, quiet: {form: "-q"}, count: {form: "-c N"}}} {
  print $verbose $quiet $count
}
