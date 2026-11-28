use helper
use lib.deep as d
use json
print ${helper.double(4)} $helper.GREETING ${helper.ready} ${d.triple(2)}
helper.shout("there")
helper.boom()
