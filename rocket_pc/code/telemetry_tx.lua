local CHANNEL = 6943
local ENCRYPTION_KEY = "antigravity_secret_key_123"

local bxor = bit32 and bit32.bxor or bit.bxor

local function toHex(str)
    return (str:gsub('.', function (c) return string.format('%02x', string.byte(c)) end))
end

local function crypt(text, key)
    local result = {}
    for i = 1, #text do
        local byte = bxor(string.byte(text, i), string.byte(key, ((i - 1) % #key) + 1))
        table.insert(result, string.char(byte))
    end
    return table.concat(result)
end

local attachedModem
for _, name in ipairs(peripheral.getNames()) do
    if peripheral.getType(name) == "modem" and peripheral.call(name, "isWireless") then
        if name == "front" or name == "back" or name == "top" or name == "bottom" or name == "left" or name == "right" then
            attachedModem = name
            break
        end
    end
end

if not attachedModem then return end

local modem = peripheral.wrap(attachedModem)

local function readPos()
    if not fs.exists("last_position.txt") then return nil end
    local f = fs.open("last_position.txt", "r")
    if not f then return nil end
    local line = f.readLine()
    f.close()
    if not line then return nil end
    local x, y, z = string.match(line, "Position:%s*([%d%.%-]+),%s*([%d%.%-]+),%s*([%d%.%-]+)")
    if x and y and z then
        return tonumber(x), tonumber(y), tonumber(z)
    end
    return nil
end

local lastX, lastY, lastZ
local lastTime

while true do
    local x, y, z = readPos()
    local now = os.clock()

    if x and y and z then
        if lastX and lastTime and now > lastTime then


            local dx = x - lastX
            local dy = y - lastY
            local dz = z - lastZ
            local dist = math.sqrt(dx*dx + dy*dy + dz*dz)

            if dist > 0 then
                local dt = now - lastTime
                local speed = dist / dt

                if speed > 0.01 then
                    local payload = {
                        id = os.getComputerID(),
                        x = x,
                        y = y,
                        z = z,
                        speed = speed
                    }
                    local encrypted = toHex(crypt(textutils.serializeJSON(payload), ENCRYPTION_KEY))
                    modem.transmit(CHANNEL, CHANNEL, encrypted)
                end


                lastX, lastY, lastZ = x, y, z
                lastTime = now
            else




                lastTime = now
            end
        else
            lastX, lastY, lastZ = x, y, z
            lastTime = now
        end
    end

    sleep(0.5)
end
