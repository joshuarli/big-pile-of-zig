let row = "é: {run: &build !local {shell: bash}, other: *build}"
let nodes: List[YamlSourceNode] = yaml.source(text: row)?[0]
print (json.encode(nodes)?)
let defs: List[YamlNode] = yaml.compose(text: "x: &a [one, two]\ny: *a\n")?[0]
print (json.encode(defs)?)
print (json.encode(yaml.source("[&x !!str 'true', *x, &x [a], *x]")?)?)
print (json.encode(yaml.compose("a: 1\nb:\n- foo\n- bar\nc: end")?)?)
