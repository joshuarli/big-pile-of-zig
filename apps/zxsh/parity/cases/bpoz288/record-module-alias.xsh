use config as c
let name = "caller"
type Local = c.Config
print (c.Config().name)
print (Local().name)
