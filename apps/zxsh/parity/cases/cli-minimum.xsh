proc fallback() -> Int { print "DEFAULT"; 2 }
cli main(value: Int, jobs: Int = fallback(), nums: List[Int] = []) with {parameters: {value: {form: "NUMBER", min: 1}, jobs: {form: "-j --jobs N", min: 3}, nums: {form: "--num N", min: 2}}} {
  print f"{value} {jobs}"
}
