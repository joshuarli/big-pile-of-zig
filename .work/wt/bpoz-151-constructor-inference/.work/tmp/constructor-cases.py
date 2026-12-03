from pathlib import Path
cases = {
 'simple': 'type Box[T] = {value: T}\nlet x = Box(value: 5)\nprint $x.value\n',
 'nested': 'type Box[T] = {values: List[T]}\nlet x = Box(values: [1, 2])\nprint ${x.values[0]}\n',
 'nested_record': 'type Box[T] = {value: T}\ntype Wrap[T] = {box: Box[T]}\nlet x = Wrap(box: Box(value: 5))\nprint $x.box.value\n',
 'conflict': 'type Pair[T] = {left: T, right: T}\nlet x = Pair(left: 1, right: "x")\n',
 'empty': 'type Box[T] = {values: List[T]}\nlet x = Box(values: [])\n',
 'null': 'type Box[T] = {value: T?}\nlet x = Box(value: null)\n',
 'phantom': 'type Phantom[T] = {label: Str}\nlet x = Phantom(label: "empty")\n',
}
for name, source in cases.items(): Path('.work/tmp/'+name+'.xsh').write_text(source)
