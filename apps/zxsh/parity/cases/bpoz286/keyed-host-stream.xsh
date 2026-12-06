p"d".mkdir()?
p"d/a.txt".write("x")?
p"d/b.TXT".write("yy")?
p"d/c".write("z")?
let stats = fs.files(p"d", stat: true)
  |> reduce-by(sum: true) { |entry|
    {key: entry.ext.lower(), value: {count: 1, size: entry.size}}
  }
print ${stats.keys().join(",")} ${stats.get("txt")?.size}
let counts = fs.files(p"d", stat: false)
  |> count { |entry|
    entry.ext.lower()
  }
print ${counts.get("txt") ?? 0} ${counts.get("") ?? 0}
let c2 = fs.children(p"d")? |> count { .kind }
print ${c2.get("file") ?? 0}
