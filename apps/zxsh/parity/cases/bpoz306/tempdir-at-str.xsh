tempdir a at "/tmp/bpoz306-literal" {
  print $a
}
let rel: RelPath = "bpoz306-rel"
tempdir b at rel {
  print $b
}
let n = "bpoz306"
tempdir c at f"/tmp/{n}" {
  print $c
}
