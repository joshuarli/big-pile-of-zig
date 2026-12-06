stream delayed_file_marker(marker: Path) [fs, error] -> Stream[Int] {
  marker.write("pulled")
  yield 7
}
stream cmd() [process, error] -> Stream[Int] {
  run true
  yield 1
}
proc main() [fs, process, error] {
  without fs {
    let rows = delayed_file_marker(p"m.txt")
  }
  without process {
    let more = cmd()
  }
}
main()
