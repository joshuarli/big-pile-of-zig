let doc = json.decode("{}")?
let item = json.get(doc, ["missing"], 0)?
