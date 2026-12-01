cli main(workers: Int = 1) with {parameters: {workers: {form: "-j N"}}} {
  print $workers
}
