let re = rx"([A-Z]+)-(\d+)"
print ${json.encode(re.find("ERR-42 OK-7"))?}
print ${json.encode(re.find("none"))?}
print ${json.encode(rx"a*".find("baab"))?}
print ${json.encode(rx"é+".find("xéé文é"))?}
print ${json.encode(rx"".find("ab"))?}
let hits = rx"[a-z]+".find("a 1 bc")
for hit in hits { print "$hit.start $hit.end $hit.text" }
print ${rx"(?m)^b+".find("a\nbb")[0].start}
print ${re.find("ERR-42 OK-7").len()}
