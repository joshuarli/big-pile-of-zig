const rows = [
  {name: "preserved", source: r"""total += cur"""},
  {name: "cleared", source: r"""cur = null"""},
]
for {name, source} in rows {
  print f"{name}: {source}"
}
