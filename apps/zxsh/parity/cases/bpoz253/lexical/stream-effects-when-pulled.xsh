stream delayed_file_marker(marker: Path) [fs, error] -> Stream[Int] {
  marker.write("pulled")
  yield 7
}

stream delayed_process_marker(marker: Path) [process, error] -> Stream[Int] {
  run sh -c "echo ran > \"$1\"" sh $marker
  yield 8
}

stream failing_command() [process, error] -> Stream[Int] {
  yield 1
  run sh -c "exit 3"
  yield 2
}

proc main() [fs, process, error] {
  let marker = p"marker.txt"
  let rows = delayed_file_marker(marker)
  print ${marker.exists()?}
  var values = []
  without fs {
    values = rows |> collect()
  }
  print ${values == [7]}
  print marker.read_text()?
  let other = p"other.txt"
  let more = delayed_process_marker(other)
  print ${other.exists()?}
  let got = more |> collect()
  print ${got == [8]}
  print ${other.exists()?}
  let failing = failing_command() |> collect()
  print "unreached"
}
main()
