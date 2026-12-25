local gps = require("custom_gps")




local modems = {
    origin = "modem_51",
    forward = "back",
    up = "modem_50"
}

local function getModemPosition(modemName)
    local x, y, z = gps.locate(2, false, modemName)
    if x and y and z then
        return vector.new(x, y, z)
    end
    return nil
end

local modemsDetected = false

local function autoDetectIfDefaultsMissing()
    if modemsDetected then return end
    local attachedModem = nil
    local networkModems = {}


    for _, name in ipairs(peripheral.getNames()) do
        if peripheral.getType(name) == "modem" and peripheral.call(name, "isWireless") then

            if name == "front" or name == "back" or name == "top" or name == "bottom" or name == "left" or name == "right" then
                attachedModem = name
            else
                table.insert(networkModems, name)
            end
        end
    end


    if attachedModem and #networkModems == 2 then
        modems.forward = attachedModem

        local posF = getModemPosition(attachedModem)
        local posA = getModemPosition(networkModems[1])
        local posB = getModemPosition(networkModems[2])

        if posF and posA and posB then

            local vecFA = (posF - posA):normalize()
            local vecBA = (posB - posA):normalize()


            local vecFB = (posF - posB):normalize()
            local vecAB = (posA - posB):normalize()


            if math.abs(vecFA:dot(vecBA)) < 0.1 then
                modems.origin = networkModems[1]
                modems.up = networkModems[2]
                modemsDetected = true
            elseif math.abs(vecFB:dot(vecAB)) < 0.1 then
                modems.origin = networkModems[2]
                modems.up = networkModems[1]
                modemsDetected = true
            end
        end
    end
end

local function getVectors()
    autoDetectIfDefaultsMissing()


    local posTable = gps.locate_multiple(0.15, {modems.origin, modems.forward, modems.up})
    local pOrigin = posTable[modems.origin]
    local pForward = posTable[modems.forward]
    local pUp = posTable[modems.up]

    if not pOrigin or not pForward or not pUp then
        local missing = ""
        if not pOrigin then missing = missing .. "Origin("..modems.origin..") " end
        if not pForward then missing = missing .. "Forward("..modems.forward..") " end
        if not pUp then missing = missing .. "Up("..modems.up..") " end
        return nil, "Could not locate all modems simultaneously. Missing: " .. missing
    end


    local trueOrigin = vector.new(pOrigin.x, pOrigin.y, pOrigin.z)


    local trueForwardDir = (pOrigin - pForward):normalize()


    pOrigin = pOrigin + trueForwardDir

    local forward = (pOrigin - pForward):normalize()
    local rawUp = (pUp - pOrigin):normalize()


    if math.abs(forward:dot(rawUp)) > 0.99 then
        return nil, "Modems are collinear! The Origin, Forward, and Up modems must form an L-shape."
    end


    local right = forward:cross(rawUp):normalize()
    local trueUp = right:cross(forward):normalize()

    return {
        forward = forward,
        up = trueUp,
        right = right,
        rawPositions = {
            origin = pOrigin,
            forward = pForward,
            up = pUp,
            trueOrigin = trueOrigin
        }
    }
end


local args = {...}
if #args == 0 or args[1] == "test" then
    autoDetectIfDefaultsMissing()
    term.clear()
    term.setCursorPos(1, 1)
    print("=== Rocket Orientation Setup ===")
    print("Using modems:")
    print("  Origin  : " .. modems.origin)
    print("  Forward : " .. modems.forward)
    print("  Up      : " .. modems.up)
    print("\nPress Ctrl+T to exit.")
    sleep(2)

    while true do
        local vecs, err = getVectors()
        if not vecs then
            term.clear()
            term.setCursorPos(1, 1)
            print("Error: " .. err)
        else
            term.clear()
            term.setCursorPos(1, 1)
            print("=== Live Rocket Vectors ===")
            print(string.format("Forward : %5.2f, %5.2f, %5.2f", vecs.forward.x, vecs.forward.y, vecs.forward.z))
            print(string.format("Up      : %5.2f, %5.2f, %5.2f", vecs.up.x, vecs.up.y, vecs.up.z))
            print(string.format("Right   : %5.2f, %5.2f, %5.2f", vecs.right.x, vecs.right.y, vecs.right.z))
            print("")
            print("Raw Positions:")
            print(string.format("Origin  : %.1f, %.1f, %.1f", vecs.rawPositions.origin.x, vecs.rawPositions.origin.y, vecs.rawPositions.origin.z))
            print(string.format("Forward : %.1f, %.1f, %.1f", vecs.rawPositions.forward.x, vecs.rawPositions.forward.y, vecs.rawPositions.forward.z))
            print(string.format("Up      : %.1f, %.1f, %.1f", vecs.rawPositions.up.x, vecs.rawPositions.up.y, vecs.rawPositions.up.z))
            print("\nMake sure your Origin and Forward modems are perfectly aligned with your rocket's nose!")
        end
        sleep(0.5)
    end
end

return {
    getVectors = getVectors,
    modems = modems
}
