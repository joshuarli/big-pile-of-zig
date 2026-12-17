proc main() {
  let fs: List[Float] = [1.5, 2.5]
  let f: Float = 1.5
  let a = run.text X=$fs printf "%s" ${fs}
  let b = run.text X=$f printf "%s" $f
  print $a
  print $b
}
