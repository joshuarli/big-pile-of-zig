pure show(v: Str, form: Bool) -> Str {
  match v.percent_decode(plus_as_space: form) {
    Ok(s) => s
    Err(e) => e.message
  }
}
for v in ["x%00", "x%01", "x%02", "x%03", "x%04", "x%05", "x%06", "x%07", "x%08", "x%09", "x%0a", "x%0b", "x%0c", "x%0d", "x%0e", "x%0f", "x%10", "x%11", "x%12", "x%13", "x%14", "x%15", "x%16", "x%17", "x%18", "x%19", "x%1a", "x%1b", "x%1c", "x%1d", "x%1e", "x%1f"] {
  print show(v, false)
  print show(v, true)
}
for v in ["x%20", "x%21", "x%22", "x%23", "x%24", "x%25", "x%26", "x%27", "x%28", "x%29", "x%2a", "x%2b", "x%2c", "x%2d", "x%2e", "x%2f", "x%30", "x%31", "x%32", "x%33", "x%34", "x%35", "x%36", "x%37", "x%38", "x%39", "x%3a", "x%3b", "x%3c", "x%3d", "x%3e", "x%3f"] {
  print show(v, false)
  print show(v, true)
}
for v in ["x%40", "x%41", "x%42", "x%43", "x%44", "x%45", "x%46", "x%47", "x%48", "x%49", "x%4a", "x%4b", "x%4c", "x%4d", "x%4e", "x%4f", "x%50", "x%51", "x%52", "x%53", "x%54", "x%55", "x%56", "x%57", "x%58", "x%59", "x%5a", "x%5b", "x%5c", "x%5d", "x%5e", "x%5f"] {
  print show(v, false)
  print show(v, true)
}
for v in ["x%60", "x%61", "x%62", "x%63", "x%64", "x%65", "x%66", "x%67", "x%68", "x%69", "x%6a", "x%6b", "x%6c", "x%6d", "x%6e", "x%6f", "x%70", "x%71", "x%72", "x%73", "x%74", "x%75", "x%76", "x%77", "x%78", "x%79", "x%7a", "x%7b", "x%7c", "x%7d", "x%7e", "x%7f"] {
  print show(v, false)
  print show(v, true)
}
for v in ["x%80", "x%81", "x%82", "x%83", "x%84", "x%85", "x%86", "x%87", "x%88", "x%89", "x%8a", "x%8b", "x%8c", "x%8d", "x%8e", "x%8f", "x%90", "x%91", "x%92", "x%93", "x%94", "x%95", "x%96", "x%97", "x%98", "x%99", "x%9a", "x%9b", "x%9c", "x%9d", "x%9e", "x%9f"] {
  print show(v, false)
  print show(v, true)
}
for v in ["x%a0", "x%a1", "x%a2", "x%a3", "x%a4", "x%a5", "x%a6", "x%a7", "x%a8", "x%a9", "x%aa", "x%ab", "x%ac", "x%ad", "x%ae", "x%af", "x%b0", "x%b1", "x%b2", "x%b3", "x%b4", "x%b5", "x%b6", "x%b7", "x%b8", "x%b9", "x%ba", "x%bb", "x%bc", "x%bd", "x%be", "x%bf"] {
  print show(v, false)
  print show(v, true)
}
for v in ["x%c0", "x%c1", "x%c2", "x%c3", "x%c4", "x%c5", "x%c6", "x%c7", "x%c8", "x%c9", "x%ca", "x%cb", "x%cc", "x%cd", "x%ce", "x%cf", "x%d0", "x%d1", "x%d2", "x%d3", "x%d4", "x%d5", "x%d6", "x%d7", "x%d8", "x%d9", "x%da", "x%db", "x%dc", "x%dd", "x%de", "x%df"] {
  print show(v, false)
  print show(v, true)
}
for v in ["x%e0", "x%e1", "x%e2", "x%e3", "x%e4", "x%e5", "x%e6", "x%e7", "x%e8", "x%e9", "x%ea", "x%eb", "x%ec", "x%ed", "x%ee", "x%ef", "x%f0", "x%f1", "x%f2", "x%f3", "x%f4", "x%f5", "x%f6", "x%f7", "x%f8", "x%f9", "x%fa", "x%fb", "x%fc", "x%fd", "x%fe", "x%ff"] {
  print show(v, false)
  print show(v, true)
}
for v in ["a%00%41", "a%0-%41", "a%0+%41", "a%0_%41", "a%0F%41", "a%0%%41", "a%0q%41", "a%0é%41", "a%-0%41", "a%--%41", "a%-+%41", "a%-_%41", "a%-F%41", "a%-%%41", "a%-q%41", "a%-é%41", "a%+0%41", "a%+-%41", "a%++%41", "a%+_%41", "a%+F%41", "a%+%%41", "a%+q%41", "a%+é%41", "a%_0%41", "a%_-%41", "a%_+%41", "a%__%41", "a%_F%41", "a%_%%41", "a%_q%41", "a%_é%41"] {
  print show(v, false)
  print show(v, true)
}
for v in ["a%F0%41", "a%F-%41", "a%F+%41", "a%F_%41", "a%FF%41", "a%F%%41", "a%Fq%41", "a%Fé%41", "a%%0%41", "a%%-%41", "a%%+%41", "a%%_%41", "a%%F%41", "a%%%%41", "a%%q%41", "a%%é%41", "a%q0%41", "a%q-%41", "a%q+%41", "a%q_%41", "a%qF%41", "a%q%%41", "a%qq%41", "a%qé%41", "a%é0%41", "a%é-%41", "a%é+%41", "a%é_%41", "a%éF%41", "a%é%%41", "a%éq%41", "a%éé%41"] {
  print show(v, false)
  print show(v, true)
}
