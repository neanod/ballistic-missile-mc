local CHANNEL = 6942
local PASSWORD = "antigravity_admin"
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

term.clear()
term.setCursorPos(1,1)
print("=== ROCKET STARTUP LISTENER ===")

local modem = peripheral.find("modem", function(n, m) return m.isWireless() end)

if not modem then
    print("ERROR: No wireless modem attached!")
    print("Please attach a wireless modem to receive launch commands.")
    return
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
local mygps = require("custom_gps")

if fs.exists("telemetry_tx.lua") then
    shell.run("bg", "telemetry_tx.lua")
end

modem.open(CHANNEL)
    print("Listening on secure channel " .. CHANNEL .. "...")
    print("Waiting for orders from Pocket PC...")

    while true do
        local event, side, recvChannel, replyChannel, message, distance = os.pullEvent("modem_message")

        if recvChannel == CHANNEL then
            local msgStr = tostring(message)
            local ok, data = pcall(textutils.unserializeJSON, msgStr)

            if ok and type(data) == "table" then
                if data.password == PASSWORD then

                    if data.cmd == "ping" and (not data.id or data.id == os.getComputerID()) then
                        print("Received secure ping. Replying...")
                        local x, y, z = mygps.locate(2, false, attachedModem)
                        local payload = {
                            status = "pong",
                            id = os.getComputerID(),
                            x = x,
                            y = y,
                            z = z
                        }
                        local encrypted = toHex(crypt(textutils.serializeJSON(payload), ENCRYPTION_KEY))
                        modem.transmit(replyChannel, CHANNEL, encrypted)


                    elseif data.cmd == "launch" and data.id == os.getComputerID() and data.x and data.y and data.z then
                        print("===================================")
                        print("VALID TARGETED LAUNCH COMMAND!")
                        print("Target: X=" .. data.x .. " Y=" .. data.y .. " Z=" .. data.z)
                        print("Initiating Flight Controller...")
                        print("===================================")


                        modem.close(CHANNEL)


                        sleep(1)


                        shell.run("flight_controller.lua", tostring(data.x), tostring(data.y), tostring(data.z))


                        print("Flight Controller exited.")
                        break
                    else
                        print("Received authorized command but invalid format or missing coordinates.")
                    end
                else
                    print("Unauthorized access attempt. Incorrect password.")
                end
            else
                print("Received malformed non-JSON data on channel.")
            end
        end
    end

