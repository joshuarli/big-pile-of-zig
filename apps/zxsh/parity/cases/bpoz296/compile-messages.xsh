for pattern in ["(",")","[","[a","[^a","[a-","[]","[z-a]","a{2,1}","a{1","a{1,","a{","a{x}","*","a**","(?=a)","(?<=a)","\\p{L}","\\q","\\","(?z)","(?)","(?i","(?-)","(?P<>a)","(?P<1>a)","(?P<a>x)(?P<a>y)","[[:foo:]]","\\1","\\x{zz}","\\x{110000}","\\xz","[a&&b]","[[a]]","(?ii)","(?--i)","\\b{start}x","\\pL"] {
  match regex.compile(pattern) { Ok(_) => print "ok $pattern"; Err(e) => print "$pattern => $e.message" }
}
