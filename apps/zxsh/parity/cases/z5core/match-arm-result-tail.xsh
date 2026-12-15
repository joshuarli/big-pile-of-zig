proc show(word: Str) [error] {
  let n = word.parse_int()?
  print $n
}

proc pick(word: Str, arg: Str) [process, error] {
  match word {
    "x" => show(arg)
    "y" => {
      eprint "y"
      show(arg)
    }
    else => {
      print "other $arg"
    }
  }
}

pick("x", "5")?
pick("y", "6")?
pick("z", "7")?
pick("y", "q")?
print "unreached"
