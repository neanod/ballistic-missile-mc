





local expect = dofile("rom/modules/main/cc/expect.lua").expect


CHANNEL_GPS = 4242

local function trilaterate(A, B, C)
    local a2b = B.vPosition - A.vPosition
    local a2c = C.vPosition - A.vPosition

    if math.abs(a2b:normalize():dot(a2c:normalize())) > 0.999 then
        return nil
    end

    local d = a2b:length()
    local ex = a2b:normalize( )
    local i = ex:dot(a2c)
    local ey = (a2c - ex * i):normalize()
    local j = ey:dot(a2c)
    local ez = ex:cross(ey)

    local r1 = A.nDistance
    local r2 = B.nDistance
    local r3 = C.nDistance

    local x = (r1 * r1 - r2 * r2 + d * d) / (2 * d)
    local y = (r1 * r1 - r3 * r3 - x * x + (x - i) * (x - i) + j * j) / (2 * j)

    local result = A.vPosition + ex * x + ey * y

    local zSquared = r1 * r1 - x * x - y * y
    if zSquared > 0 then
        local z = math.sqrt(zSquared)
        local result1 = result + ez * z
        local result2 = result - ez * z

        local rounded1, rounded2 = result1:round(0.01), result2:round(0.01)
        if rounded1.x ~= rounded2.x or rounded1.y ~= rounded2.y or rounded1.z ~= rounded2.z then
            return rounded1, rounded2
        else
            return rounded1
        end
    end
    return result:round(0.01)

end

local function narrow(p1, p2, fix)
    local dist1 = math.abs((p1 - fix.vPosition):length() - fix.nDistance)
    local dist2 = math.abs((p2 - fix.vPosition):length() - fix.nDistance)

    if math.abs(dist1 - dist2) < 0.01 then
        return p1, p2
    elseif dist1 < dist2 then
        return p1:round(0.01)
    else
        return p2:round(0.01)
    end
end










function locate(_nTimeout, _bDebug, _sModemName)
    expect(1, _nTimeout, "number", "nil")
    expect(2, _bDebug, "boolean", "nil")
    expect(3, _sModemName, "string", "nil")

    if commands then
        return commands.getBlockPosition()
    end


    local sModemSide = _sModemName
    if not sModemSide then
        for _, sSide in ipairs(peripheral.getNames()) do
            if peripheral.getType(sSide) == "modem" and peripheral.call(sSide, "isWireless") then
                sModemSide = sSide
                break
            end
        end
    end

    if sModemSide == nil then
        if _bDebug then
            print("No wireless modem attached")
        end
        return nil
    end

    if _bDebug then
        print("Finding position...")
    end


    local modem = peripheral.wrap(sModemSide)
    local bCloseChannel = false
    if not modem.isOpen(CHANNEL_GPS) then
        modem.open(CHANNEL_GPS)
        bCloseChannel = true
    end


    modem.transmit(CHANNEL_GPS, CHANNEL_GPS, { type = "SECURE_PING", password = "my_secret_password" })


    local tFixes = {}
    local pos1, pos2 = nil, nil
    local timeout = os.startTimer(_nTimeout or 2)
    while true do
        local e, p1, p2, p3, p4, p5 = os.pullEvent()
        if e == "modem_message" then

            local sSide, sChannel, sReplyChannel, tMessage, nDistance = p1, p2, p3, p4, p5
            if sSide == sModemSide and sChannel == CHANNEL_GPS and sReplyChannel == CHANNEL_GPS and nDistance then

                if type(tMessage) == "table" and #tMessage == 3 and tonumber(tMessage[1]) and tonumber(tMessage[2]) and tonumber(tMessage[3]) then
                    local tFix = { vPosition = vector.new(tMessage[1], tMessage[2], tMessage[3]), nDistance = nDistance }
                    if _bDebug then
                        print(tFix.nDistance .. " metres from " .. tostring(tFix.vPosition))
                    end
                    if tFix.nDistance == 0 then
                        pos1, pos2 = tFix.vPosition, nil
                    else


                        local insIndex = math.min(3, #tFixes + 1)
                        for i, older in pairs(tFixes) do
                            if (older.vPosition - tFix.vPosition):length() < 1 then
                                insIndex = i
                                break
                            end
                        end
                        tFixes[insIndex] = tFix

                        if #tFixes >= 3 then
                            if not pos1 then
                                pos1, pos2 = trilaterate(tFixes[1], tFixes[2], tFixes[3])
                            else
                                pos1, pos2 = narrow(pos1, pos2, tFixes[3])
                            end
                        end
                    end
                    if pos1 and not pos2 then
                        break
                    end
                end
            end

        elseif e == "timer" then

            local timer = p1
            if timer == timeout then
                break
            end

        end
    end


    if bCloseChannel then
        modem.close(CHANNEL_GPS)
    end

    os.cancelTimer(timeout)


    if pos1 and pos2 then
        if _bDebug then
            print("Ambiguous position")
            print("Could be " .. pos1.x .. "," .. pos1.y .. "," .. pos1.z .. " or " .. pos2.x .. "," .. pos2.y .. "," .. pos2.z)
        end
        return nil
    elseif pos1 then
        if _bDebug then
            print("Position is " .. pos1.x .. "," .. pos1.y .. "," .. pos1.z)
        end
        return pos1.x, pos1.y, pos1.z
    else
        if _bDebug then
            print("Could not determine position")
        end
        return nil
    end
end


function locate_multiple(_nTimeout, _tModemNames)
    expect(1, _nTimeout, "number", "nil")
    expect(2, _tModemNames, "table")

    local modems = {}
    local fixes = {}
    local pos1s = {}
    local pos2s = {}
    local positions = {}

    for _, name in ipairs(_tModemNames) do
        local m = peripheral.wrap(name)
        if m then
            local wasOpen = m.isOpen(CHANNEL_GPS)
            table.insert(modems, {name=name, m=m, wasOpen=wasOpen})
            if not wasOpen then m.open(CHANNEL_GPS) end
            fixes[name] = {}
        end
    end



    if #modems > 0 then
        modems[1].m.transmit(CHANNEL_GPS, CHANNEL_GPS, { type = "SECURE_PING", password = "my_secret_password" })
    end

    local timeout = os.startTimer(_nTimeout or 2)
    local completedCount = 0

    while true do
        local e, p1, p2, p3, p4, p5 = os.pullEvent()
        if e == "modem_message" then
            local sSide, sChannel, sReplyChannel, tMessage, nDistance = p1, p2, p3, p4, p5
            if sChannel == CHANNEL_GPS and sReplyChannel == CHANNEL_GPS and nDistance then
                if type(tMessage) == "table" and #tMessage == 3 and tonumber(tMessage[1]) and tonumber(tMessage[2]) and tonumber(tMessage[3]) then
                    local tFix = { vPosition = vector.new(tMessage[1], tMessage[2], tMessage[3]), nDistance = nDistance }

                    local mFixes = fixes[sSide]
                    if mFixes and not positions[sSide] then
                        if tFix.nDistance == 0 then
                            positions[sSide] = tFix.vPosition
                            completedCount = completedCount + 1
                        else
                            local insIndex = math.min(3, #mFixes + 1)
                            for i, older in pairs(mFixes) do
                                if (older.vPosition - tFix.vPosition):length() < 1 then
                                    insIndex = i
                                    break
                                end
                            end
                            mFixes[insIndex] = tFix

                            if #mFixes >= 3 then
                                if not pos1s[sSide] then
                                    pos1s[sSide], pos2s[sSide] = trilaterate(mFixes[1], mFixes[2], mFixes[3])
                                else
                                    pos1s[sSide], pos2s[sSide] = narrow(pos1s[sSide], pos2s[sSide], mFixes[3])
                                end

                                if pos1s[sSide] and not pos2s[sSide] then
                                    positions[sSide] = pos1s[sSide]
                                    completedCount = completedCount + 1
                                end
                            end
                        end
                    end
                end
            end
        elseif e == "timer" then
            if p1 == timeout then break end
        end

        if completedCount >= #modems then
            break
        end
    end

    for _, item in ipairs(modems) do
        if not item.wasOpen then item.m.close(CHANNEL_GPS) end
    end

    os.cancelTimer(timeout)

    local result = {}
    for _, name in ipairs(_tModemNames) do
        result[name] = positions[name]
    end
    return result
end

return {
    locate = locate,
    locate_multiple = locate_multiple
}