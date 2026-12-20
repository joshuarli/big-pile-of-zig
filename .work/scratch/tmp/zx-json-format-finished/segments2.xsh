let status = process.run(process.command_argv("false", ["alias"]))?
print (json.encode(status.segments)?)
let missing = process.run(process.command_argv("zxsh-missing-command-segments", ["alias"]))?
print (json.encode(missing.segments)?)
let pipeline = run true | run false
print (json.encode(pipeline.segments)?)
