local mygps = require("custom_gps")

local x, y, z = mygps.locate()

print(x .. " " .. y .. " " .. z)