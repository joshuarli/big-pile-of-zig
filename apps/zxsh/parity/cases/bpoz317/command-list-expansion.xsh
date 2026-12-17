proc main() {
  let ss: List[Str] = ["a", "b"]
  let ps: List[Path] = [p"/a", p"/b"]
  let is: List[Int] = [1, 2]
  let bs: List[Bool] = [true, false]
  let ds: List[Duration] = [1s, 2s]
  let plain = run.text printf "[%s]" ${ss}
  assert plain == "[a][b]"
  let mixed = run.text printf "[%s]" pre ${ss} post
  assert mixed == "[pre][a][b][post]"
  let paths = run.text printf "[%s]" ${ps}
  assert paths == "[/a][/b]"
  let ints = run.text printf "[%s]" ${is}
  assert ints == "[1][2]"
  let bools = run.text printf "[%s]" ${bs}
  assert bools == "[true][false]"
  let durations = run.text printf "[%s]" ${ds}
  assert durations == "[1s][2s]"
  let empty: List[Str] = []
  let empty_out = run.text printf "<%s>" ${empty}
  assert empty_out == "<>"
  let one: List[Str] = ["printf"]
  let one_out = run.text $one "[%s]" ok
  assert one_out == "[ok]"
  let captured = run.capture --text printf "[%s]" ${ss}
  assert captured.stdout == "[a][b]"
  let status = run.status true ${is}
  assert status.exited_with(0)
  let dirs: List[Path] = [p"/one", p"/two"]
  let joined = run.text XSH_PATH_LIST=$dirs printenv XSH_PATH_LIST
  assert joined.trim() == "/one:/two"
  let one_str: List[Str] = ["only"]
  let one_str_out = run.text X=$one_str printenv X
  assert one_str_out.trim() == "only"
  let one_int: List[Int] = [7]
  let one_int_out = run.text X=$one_int printenv X
  assert one_int_out.trim() == "7"
  let one_bool: List[Bool] = [true]
  let one_bool_out = run.text X=$one_bool printenv X
  assert one_bool_out.trim() == "true"
  let one_dur: List[Duration] = [1s]
  let one_dur_out = run.text X=$one_dur printenv X
  assert one_dur_out.trim() == "1s"
  let rels: List[RelPath] = [p"a/b", p"c/d"]
  let rel_args = run.text printf "[%s]" ${rels}
  assert rel_args == "[a/b][c/d]"
  let rel_env = run.text X=$rels printenv X
  assert rel_env.trim() == "a/b:c/d"
  let rel: RelPath = p"x/y"
  let rel_word = run.text printf "%s" $rel
  assert rel_word == "x/y"
  let lines = run.stream --text printf "[%s]" ${ss} |> collect()
  assert lines.join("") == "[a][b]"
  let stream_env = run.stream --text XSH_PATH_LIST=$dirs printenv XSH_PATH_LIST |> collect()
  assert stream_env.join("").trim() == "/one:/two"
  print "ok"
}
