use core.lib.smart_json as j
let good = json.decode("{\"members\":[{\"key\":\"k\",\"value\":[true,null,2,\"str\"]}]}")?
print j.render(good, true)
print j.render(good)
print j.render(json.decode("{\"members\":[{\"key\":\"x\",\"value\":false},{\"key\":false,\"value\":true}]}")?, true)
print j.render(json.decode("{\"members\":[{\"key\":\"x\"}]}")?, true)
print j.render({members: [{key: "k", value: p"x"}]}, true)
