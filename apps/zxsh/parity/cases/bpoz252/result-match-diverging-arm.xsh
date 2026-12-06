proc names(path_text: Str) [fs, error, process] -> List[Str] {
  match fp"{path_text}".read_lines() {
    Ok(lines) => {
      let kept = collect {
        for line in lines {
          yield line when line != ""
        }
      }
      kept
    }
    Err(failure) => {
      print "cannot open"
      exit 3
    }
  }
}

proc first_or_return(values: Result[Int]) [io] -> Int {
  let chosen = match values {
    Err(failure) => {
      print "returning early"
      return -1
    }
    Ok(value) => value
  }
  chosen * 2
}

tempdir dir {
  let listing = fp"{dir}/names.txt"
  listing.write("a\n\nb\n")
  print ${names(f"{listing}").len()}
  print ${first_or_return(Ok(21))}
  print ${first_or_return("x".parse_int())}
  print ${names(f"{dir}/missing").len()}
  print "unreachable"
}
