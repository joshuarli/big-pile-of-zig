proc main() {
  var spelled = 1
  spelled = spelled + (if true {
    spelled = 10
    5
  } else {
    0
  })
  var a = 1
  let b = a * (if true {
    a = 10
    3
  } else {
    0
  })
  var s = "a"
  s = s + (if true {
    s = "z"
    "b"
  } else {
    ""
  })
  var pushed = ["old"]
  pushed = pushed.push(if true {
    pushed = ["new"]
    "added"
  } else {
    ""
  })
  print "${spelled} ${b} ${a} ${s} ${pushed.len()} ${pushed[0]}"
}
main()
