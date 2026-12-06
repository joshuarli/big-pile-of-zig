stream numbers(limit: Int) [] {
  for n in [1, 2, 3] {
    if n <= limit { yield n * 10 }
  }
}

tempdir dir {
  fp"{dir}/beta".write("1")
  fp"{dir}/alpha".write("2")
  let names = fs.children(fp"{dir}", ordered: true)?.collect()
  print "children ${names.len()}"
  for child in fs.children(fp"{dir}", ordered: true)?.collect() {
    print $child.name
  }
}
let listed = [3, 1, 2].collect()
print "list ${listed[0]} ${listed.len()}"
let produced = numbers(2).collect()
print "stream ${produced[0]} ${produced.len()}"
let doubled = (numbers(3) |> map { |n| n * 2 }).collect()
print "mapped ${doubled[2]} ${doubled.len()}"
