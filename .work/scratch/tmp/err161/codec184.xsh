type Port = {port: Int}
let value = codec.decode_as(text: "port=1", format: "ini", Port)
