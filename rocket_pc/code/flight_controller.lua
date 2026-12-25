local vectors = require("vectors")
local guidance = require("guidance")
local config = require("guidance_config")

local args = {...}
local argX = tonumber(args[1]) or -1815
local argY = tonumber(args[2]) or 62
local argZ = tonumber(args[3]) or 476

local phase = "ASCENT"
local lastTime = os.clock()
local lastOrigin = nil
local lastOriginTime = os.clock()

local guidanceState = {
    lastPitchErr = 0,
    lastYawErr = 0
}

local logBuffer = {}
local MAX_BUFFER_SIZE = 40
local isLogging = false
local logFile = nil

local function captureFrame(dt, pos, vecs, targetDir, pitchErr, yawErr, rawPitchRate, rawYawRate, pitchCmd, yawCmd)
    return {
        time = os.clock(),
        dt = dt,
        pos = pos,
        forward = vecs.forward,
        up = vecs.up,
        right = vecs.right,
        targetDir = targetDir,
        pitchErr = pitchErr,
        yawErr = yawErr,
        pitchRate = rawPitchRate,
        yawRate = rawYawRate,
        pitchCmd = pitchCmd,
        yawCmd = yawCmd
    }
end

local function formatFrame(f)
    return string.format("Time:%d dt:%.3f | Pos:%.1f,%.1f,%.1f | Fwd:%.2f,%.2f,%.2f | Up:%.2f,%.2f,%.2f | Rgt:%.2f,%.2f,%.2f | PErr:%.3f YErr:%.3f | PRate:%.3f YRate:%.3f | PCmd:%.1f YCmd:%.1f\n",
        f.time, f.dt,
        f.pos.x, f.pos.y, f.pos.z,
        f.forward.x, f.forward.y, f.forward.z,
        f.up.x, f.up.y, f.up.z,
        f.right.x, f.right.y, f.right.z,
        f.pitchErr, f.yawErr,
        f.pitchRate, f.yawRate,
        f.pitchCmd, f.yawCmd
    )
end

local tickCount = 0
local anomalyTicks = 0
local anomalyThreshold = 10
local lastPosTime = 0
local startTime = os.clock()
local lastPhase = "START"
local startAltitude = nil
local brakeTicks = 0
local glitchCount = 0

if fs.exists("telemetry.log") then
    if fs.exists("telemetry.log.bak") then fs.delete("telemetry.log.bak") end
    fs.move("telemetry.log", "telemetry.log.bak")
end
local tFile = fs.open("telemetry.log", "w")
tFile.write("=== Flight Telemetry Log ===\n")
tFile.write("Time(s) | Phase | Pos(x,y,z) | FwdSpeed | DriftDeg | PitchErr | YawErr | Thrust(T,B,L,R)\n")
tFile.close()

term.clear()
print("=== Rocket Flight Controller ===")


local controlNetworkPeripherals = {}

local function discoverControlThruster(side)
    local pType = peripheral.getType(side)
    print("Checking side: " .. side .. " | Type: " .. tostring(pType))


    if pType == "modem" then
        local modem = peripheral.wrap(side)
        if modem.getNamesRemote then
            local remotes = modem.getNamesRemote()


            local foundThrusters = {}
            for _, name in ipairs(remotes) do
                controlNetworkPeripherals[name] = true
                if peripheral.hasType and peripheral.hasType(name, "thruster") then
                    table.insert(foundThrusters, name)
                elseif peripheral.getType(name) == "thruster" then
                    table.insert(foundThrusters, name)
                end
            end

            print("  Modem found on " .. side .. ". Thrusters seen: " .. #foundThrusters)

            if #foundThrusters == 1 then
                return peripheral.wrap(foundThrusters[1])
            elseif #foundThrusters > 1 then
                print("  ERROR: The cable on the " .. side .. " modem touched the main network!")
                print("  It sees " .. #foundThrusters .. " thrusters. It must only see 1!")
                return nil
            end
        end
    end


    if peripheral.hasType and peripheral.hasType(side, "thruster") then
        print("  Found thruster placed directly on " .. side)
        return peripheral.wrap(side)
    elseif pType == "thruster" then
        print("  Found thruster placed directly on " .. side)
        return peripheral.wrap(side)
    end

    print("  Failed to find a thruster on " .. side)
    return nil
end

local pTop = discoverControlThruster("top")
local pBottom = discoverControlThruster("bottom")
local pLeft = discoverControlThruster("left")
local pRight = discoverControlThruster("right")

if not pTop or not pBottom or not pLeft or not pRight then
    print("\nWARNING: Could not find all 4 control thrusters!")
    print("- Top: " .. tostring(pTop ~= nil))
    print("- Bottom: " .. tostring(pBottom ~= nil))
    print("- Left: " .. tostring(pLeft ~= nil))
    print("- Right: " .. tostring(pRight ~= nil))
    print("\nTroubleshooting:")
    print("1. Are the modems physically touching the top, bottom, left, and right sides of the computer?")
    print("2. Are the modems on the computer AND on the thrusters turned ON (red ring)?")
    sleep(10)
    return
end


local fluidVessels = {}
local allThrusters = {}
local barrels = {}
local portableEngines = {}

for _, name in ipairs(peripheral.getNames()) do
    if name ~= "top" and name ~= "bottom" and name ~= "left" and name ~= "right" and name ~= "front" and name ~= "back" then
        if not controlNetworkPeripherals[name] then
            local pType = peripheral.getType(name)


        if peripheral.hasType and peripheral.hasType(name, "fluid_storage") then
            table.insert(fluidVessels, name)
        elseif pType == "fluid_storage" or pType == "create_connected:fluid_vessel" then
            table.insert(fluidVessels, name)
        end


        if peripheral.hasType and peripheral.hasType(name, "thruster") then
            table.insert(allThrusters, name)
        elseif pType == "thruster" then
            table.insert(allThrusters, name)
        end


        if pType == "minecraft:barrel" or string.find(name, "barrel") then
            table.insert(barrels, name)
        end


        if pType == "simulated:portable_engine" or string.find(name, "portable_engine") then
            table.insert(portableEngines, name)
        end
        end
    end
end
print("Detected " .. #fluidVessels .. " fluid vessels, " .. #allThrusters .. " booster thrusters, " .. #barrels .. " barrels, and " .. #portableEngines .. " engines.")

local function fingerprintControlThrusters()
    local ctrlSet = {}
    local allWraps = {}
    for _, name in ipairs(allThrusters) do
        local t = peripheral.wrap(name)
        if t and t.setPowerNormalized then
            table.insert(allWraps, { name = name, p = t })
            pcall(t.setPowerNormalized, 0.0)
        end
    end
    local marks = {
        { p = pTop,    val = 3.0 / 15.0 },
        { p = pBottom, val = 6.0 / 15.0 },
        { p = pLeft,   val = 9.0 / 15.0 },
        { p = pRight,  val = 12.0 / 15.0 },
    }
    for _, m in ipairs(marks) do
        if m.p and m.p.setPowerNormalized then
            pcall(m.p.setPowerNormalized, m.val)
        end
    end
    for attempt = 1, 5 do
        sleep(0.15)
        local count = 0
        ctrlSet = {}
        for _, item in ipairs(allWraps) do
            local ok, v = pcall(item.p.getThrottle or item.p.getPower or function() return 0 end)
            if ok and type(v) == "number" then
                if v > 1.0 then v = v / 15.0 end
                for _, m in ipairs(marks) do
                    if math.abs(v - m.val) < 0.05 then
                        ctrlSet[item.name] = true
                        count = count + 1
                    end
                end
            end
        end
        if count == 4 then break end
    end
    for _, m in ipairs(marks) do
        if m.p and m.p.setPowerNormalized then
            pcall(m.p.setPowerNormalized, 0.0)
        end
    end
    local boosters = {}
    for _, item in ipairs(allWraps) do
        if not ctrlSet[item.name] then
            table.insert(boosters, item.p)
        end
    end
    return boosters, ctrlSet
end

local boosterThrusters, ctrlThrusterNames = fingerprintControlThrusters()
local aBoostRatio = #boosterThrusters / 4.0
local bf = fs.open("booster_info.txt", "w")
if bf then
    bf.write("total_front_thrusters=" .. #allThrusters .. "\n")
    bf.write("booster_count=" .. #boosterThrusters .. "\n")
    for i, n in ipairs(allThrusters) do
        bf.write(i .. ": " .. n .. (ctrlThrusterNames[n] and " [CTRL]" or " [BOOST]") .. "\n")
    end
    bf.close()
end


local function refuelEngines()
    for _, thrusterTarget in ipairs(allThrusters) do
        local t = peripheral.wrap(thrusterTarget)
        if t and t.pullFluid then
            for _, vessel in ipairs(fluidVessels) do

                pcall(t.pullFluid, vessel)
            end
        end
    end
end




local function applyDifferential(base, cmd)
    local sideA = base + cmd
    local sideB = base - cmd

    if sideA > 15 then
        local excess = sideA - 15
        sideA = 15
        sideB = sideB - excess
    elseif sideB > 15 then
        local excess = sideB - 15
        sideB = 15
        sideA = sideA - excess
    end


    sideA = math.max(0, sideA)
    sideB = math.max(0, sideB)


    return sideA, sideB
end

local p_baseThrust = 0
local p_boostThrust = 0
local p_pitchCmd, p_yawCmd, p_pitchErr, p_yawErr = 0, 0, 0, 0
local p_tThrust, p_bThrust, p_lThrust, p_rThrust = 0, 0, 0, 0
local p_targetDir = vector.new(0, 1, 0)
local p_speedError, p_driftDeg = 0, 0
local p_actualVel = vector.new(0, 0, 0)
local p_forwardSpeed = 0

local function mainFlightLoop()
    while true do
    local vecs, err = vectors.getVectors()
    local now = os.clock()
    local dt = now - lastTime
    if dt <= 0 then dt = 0.05 end

    if not vecs then
        term.setCursorPos(1, 2)
        print("GPS Error: " .. err .. string.rep(" ", 30))



        local bThrust, tThrust = applyDifferential(config.BaseThrustHover, 0)
        local lThrust, rThrust = applyDifferential(config.BaseThrustHover, 0)

        local thrustTasks = {}
        if pTop then table.insert(thrustTasks, function() pTop.setPowerNormalized(tThrust / 15.0) end) end
        if pBottom then table.insert(thrustTasks, function() pBottom.setPowerNormalized(bThrust / 15.0) end) end
        if pLeft then table.insert(thrustTasks, function() pLeft.setPowerNormalized(lThrust / 15.0) end) end
        if pRight then table.insert(thrustTasks, function() pRight.setPowerNormalized(rThrust / 15.0) end) end
        for _, bt in ipairs(boosterThrusters) do
            table.insert(thrustTasks, function() bt.setPowerNormalized(0.0) end)
        end
        if #thrustTasks > 0 then parallel.waitForAll(table.unpack(thrustTasks)) end
    else
        local pos = vecs.rawPositions.origin
        local truePos = vecs.rawPositions.trueOrigin


        local actualVel = vector.new(0, 0, 0)
        local forwardSpeed = 0
        local ticksElapsed = 1.0
        if lastOrigin then
            local timeSinceOrigin = now - lastOriginTime
            if timeSinceOrigin <= 0 then timeSinceOrigin = 0.05 end
            ticksElapsed = math.max(1.0, timeSinceOrigin / 0.05)
            actualVel = (truePos - lastOrigin) / ticksElapsed



            forwardSpeed = actualVel:dot(vecs.forward)
        end


        local velBS = actualVel * 20.0
        local truePhysicalSpeed = velBS:length()
        local prevVelBS = (p_actualVel or vector.new(0, 0, 0)) * 20.0
        local accelJump = lastOrigin and (velBS - prevVelBS):length() or 0
        local maxAccelJump = 140.0 + (ticksElapsed * 25.0)
        local isGpsGlitch = (truePhysicalSpeed > 900) or (lastOrigin and accelJump > maxAccelJump)
        if isGpsGlitch then
            glitchCount = glitchCount + 1
            if glitchCount >= 3 then
                isGpsGlitch = false
                glitchCount = 0
            end
        else
            glitchCount = 0
        end

        local targetDir = vector.new(0, 1, 0)
        local desiredThrust = vector.new(0, 1, 0)
        local targetVel = vector.new(0, 0, 0)
        local speedError = 0
        local baseThrust = 0
        local boostThrust = 0
        local pitchCmd, yawCmd, pitchErr, yawErr = 0, 0, 0, 0
        local bThrust, tThrust, lThrust, rThrust = 0, 0, 0, 0
        local driftDeg = 0

        if isGpsGlitch then
            targetDir = p_targetDir
            speedError = p_speedError
            baseThrust = p_baseThrust
            boostThrust = p_boostThrust
            pitchCmd, yawCmd, pitchErr, yawErr = p_pitchCmd, p_yawCmd, p_pitchErr, p_yawErr
            bThrust, tThrust, lThrust, rThrust = p_bThrust, p_tThrust, p_lThrust, p_rThrust
            driftDeg = p_driftDeg
            actualVel = p_actualVel
            forwardSpeed = p_forwardSpeed
        else

            if not startAltitude then startAltitude = pos.y end

            local targetPos = vector.new(argX, argY, argZ)
            local toTarget = targetPos - pos
            local dist3D = toTarget:length()
            local toTargetXZ = vector.new(toTarget.x, 0, toTarget.z)
            local hzDist = toTargetXZ:length()
            local horizDir = (hzDist > 0.001) and (toTargetXZ / hzDist) or vector.new(1, 0, 0)

            local velXZ = vector.new(velBS.x, 0, velBS.z)
            local vAlong = velXZ:dot(horizDir)
            local vLatVec = velXZ - (horizDir * vAlong)
            local speedBS = velBS:length()

            local gEst = 9.81
            local kDrag = 0.0755
            local aEst = 17.4 * (1.0 + aBoostRatio)
            local diveAlt = 4200.0

            if phase == "ASCENT" then
                config.P_Pitch, config.P_Yaw = 10.0, 10.0
                config.D_Pitch, config.D_Yaw = 26.0, 26.0
                targetDir = vector.new(-velBS.x * 0.04, 1.0, -velBS.z * 0.04):normalize()
                baseThrust = 15.0
                boostThrust = 0.0
                speedError = 0

                if pos.y >= startAltitude + 35.0 then
                    phase = "BOOST"
                end

            elseif phase == "BOOST" then
                config.P_Pitch, config.P_Yaw = 14.0, 14.0
                config.D_Pitch, config.D_Yaw = 28.0, 28.0
                if pos.y > diveAlt - 400.0 and hzDist > 1500.0 then
                    local altErr = diveAlt - pos.y
                    local pb = math.max(-0.35, math.min(0.60, (altErr * 0.002) - (velBS.y * 0.01)))
                    local steerXZ = (horizDir - (vLatVec * 0.025)):normalize()
                    targetDir = (steerXZ + vector.new(0, pb, 0)):normalize()
                else
                    local toApex = vector.new(targetPos.x - pos.x, diveAlt - pos.y, targetPos.z - pos.z)
                    local uApex = toApex:normalize()
                    local vPerpA = velBS - (uApex * velBS:dot(uApex))
                    targetDir = (uApex - (vPerpA * 0.0018)):normalize()
                end
                baseThrust = 15.0
                local boostAlign = vecs.forward:dot(targetDir)
                boostThrust = (boostAlign > 0.90) and 15.0 or 0.0
                speedError = 0

                local turnLeadDist = math.max(850.0, velXZ:length() * 3.8)
                if hzDist < turnLeadDist then
                    phase = "TERMINAL"
                end

            elseif phase == "TERMINAL" then
                config.P_Pitch, config.P_Yaw = 24.0, 24.0
                config.D_Pitch, config.D_Yaw = 32.0, 32.0

                local uLos = (dist3D > 0.001) and (toTarget / dist3D) or vector.new(0, -1, 0)
                local gVec = vector.new(0, -gEst, 0)
                local vClose = math.max(50.0, velBS:dot(uLos))
                local aAlong = math.max(0.0, (aEst * 0.85) + gVec:dot(uLos) - (kDrag * vClose))
                local tGo
                if aAlong > 0.5 then
                    tGo = (-vClose + math.sqrt((vClose * vClose) + (2.0 * aAlong * dist3D))) / aAlong
                else
                    tGo = dist3D / vClose
                end
                tGo = math.max(0.10, tGo)

                local vPerp = velBS - (uLos * velBS:dot(uLos))
                local gPerp = gVec - (uLos * gVec:dot(uLos))

                local N = 4.8
                local aPerpReq = ((vPerp * (-N / tGo)) - gPerp)
                local aPerpMag = aPerpReq:length()

                local aCmd
                if aPerpMag >= 0.94 * aEst then
                    local aPerpDir = aPerpReq / aPerpMag
                    aCmd = (uLos * (0.34 * aEst)) + (aPerpDir * (0.94 * aEst))
                else
                    local aPar = math.sqrt(math.max(0.0, (aEst * aEst) - (aPerpMag * aPerpMag)))
                    aCmd = (uLos * aPar) + aPerpReq
                end

                targetDir = aCmd:normalize()
                local align = vecs.forward:dot(targetDir)
                if align > 0.72 then
                    baseThrust = 15.0
                    boostThrust = 15.0
                elseif align > 0.40 then
                    baseThrust = 6.0
                    boostThrust = 0.0
                else
                    baseThrust = 0.0
                    boostThrust = 0.0
                end
                speedError = 0
            end


        baseThrust = math.max(0, math.min(15, baseThrust))


        pitchCmd, yawCmd, pitchErr, yawErr = guidance.calculate(targetDir, vecs, dt, guidanceState)

        if config.InvertYaw then
            yawCmd = -yawCmd
        end

        if baseThrust < 1.0 then
            pitchCmd = pitchCmd * 1.8
            yawCmd = yawCmd * 1.8
        end





        local rawPitchRate = guidanceState.rawPitchRate or 0
        local rawYawRate = guidanceState.rawYawRate or 0
        local frame = captureFrame(dt, pos, vecs, targetDir, pitchErr, yawErr, rawPitchRate, rawYawRate, pitchCmd, yawCmd)

        local isAnomaly = math.abs(rawPitchRate) > 1.25 or math.abs(rawYawRate) > 1.25

        if isAnomaly then
            anomalyTicks = anomalyTicks + 1
        else
            anomalyTicks = 0
            if isLogging then
                isLogging = false
                if logFile then
                    logFile.write("=== EVENT END ===\n\n")
                    logFile.close()
                    logFile = nil
                end
            end
        end

        if anomalyTicks >= anomalyThreshold then
            if not isLogging then
                isLogging = true
                logFile = fs.open("flight_log.txt", "a")
                logFile.write("=== ANOMALY DETECTED AT " .. tostring(os.clock()) .. " ===\n")
                logFile.write("--- PRE-EVENT LOG ---\n")
                for _, bufFrame in ipairs(logBuffer) do
                    logFile.write(formatFrame(bufFrame))
                end
                logFile.write("--- EVENT START ---\n")
            end
        end

        if isLogging then
            if logFile then
                logFile.write(formatFrame(frame))
                logFile.flush()
            end
        else
            table.insert(logBuffer, frame)
            if #logBuffer > MAX_BUFFER_SIZE then
                table.remove(logBuffer, 1)
            end
        end

        if phase ~= lastPhase then
            local f = fs.open("telemetry.log", "a")
            if f then
                local elapsed = now - startTime
                f.write(string.format("%.1f | >>> PHASE CHANGE: %s -> %s <<<\n", elapsed, lastPhase, phase))
                f.close()
            end
            lastPhase = phase
        end




        bThrust, tThrust = applyDifferential(baseThrust, pitchCmd)



        lThrust, rThrust = applyDifferential(baseThrust, yawCmd)


        local vLenXZ = math.sqrt(actualVel.x^2 + actualVel.z^2)
        local fLenXZ = math.sqrt(vecs.forward.x^2 + vecs.forward.z^2)
        if vLenXZ > 0.1 and fLenXZ > 0.001 then
            local aVel = math.atan2(actualVel.z, actualVel.x)
            local aFwd = math.atan2(vecs.forward.z, vecs.forward.x)
            local diff = aFwd - aVel
            while diff > math.pi do diff = diff - 2 * math.pi end
            while diff < -math.pi do diff = diff + 2 * math.pi end
            driftDeg = diff * 180 / math.pi
        end

        p_targetDir = targetDir
        p_speedError = speedError
        p_baseThrust = baseThrust
        p_boostThrust = boostThrust
        p_pitchCmd, p_yawCmd, p_pitchErr, p_yawErr = pitchCmd, yawCmd, pitchErr, yawErr
        p_bThrust, p_tThrust, p_lThrust, p_rThrust = bThrust, tThrust, lThrust, rThrust
        p_driftDeg = driftDeg
        p_actualVel = actualVel
        p_forwardSpeed = forwardSpeed
        end


        if now - lastPosTime >= 0.5 then
            lastPosTime = now
            local fPos = fs.open("last_position.txt", "w")
            if fPos then
                fPos.write(string.format("Position: %.1f, %.1f, %.1f\n", pos.x, pos.y, pos.z))
                fPos.close()
            end

            if math.abs(forwardSpeed) >= 0.01 then
                local trajExists = fs.exists("trajectory.csv")
                local fTraj = fs.open("trajectory.csv", "a")
                if fTraj then
                    if not trajExists then
                        fTraj.write("time,x,y,z,speed,target_x,target_y,target_z\n")
                    end
                    local elapsed = now - startTime
                    fTraj.write(string.format("%.1f,%.1f,%.1f,%.1f,%.1f,%.1f,%.1f,%.1f\n", elapsed, pos.x, pos.y, pos.z, forwardSpeed, argX, argY, argZ))
                    fTraj.close()
                end
            end

            local fTel = fs.open("telemetry.log", "a")
            if fTel then
                local elapsed = now - startTime
                local glitchSign = isGpsGlitch and "*" or " "
                fTel.write(string.format("%.1f%s| %s | %.1f,%.1f,%.1f | %.1f | %4.0f | %.2f | %.2f | %d,%d,%d,%d\n",
                    elapsed, glitchSign, phase, pos.x, pos.y, pos.z, forwardSpeed, driftDeg, pitchErr, yawErr, tThrust, bThrust, lThrust, rThrust))
                fTel.close()
            end
        end






        local thrustTasks = {}
        if pTop then table.insert(thrustTasks, function() pTop.setPowerNormalized(tThrust / 15.0) end) end
        if pBottom then table.insert(thrustTasks, function() pBottom.setPowerNormalized(bThrust / 15.0) end) end
        if pLeft then table.insert(thrustTasks, function() pLeft.setPowerNormalized(lThrust / 15.0) end) end
        if pRight then table.insert(thrustTasks, function() pRight.setPowerNormalized(rThrust / 15.0) end) end
        for _, bt in ipairs(boosterThrusters) do
            table.insert(thrustTasks, function() bt.setPowerNormalized(boostThrust / 15.0) end)
        end

        if #thrustTasks > 0 then
            parallel.waitForAll(table.unpack(thrustTasks))
        end


        term.setCursorPos(1, 2)
        print(string.format("Phase      : %s          ", phase))
        print(string.format("Position   : %5.1f %5.1f %5.1f  ", pos.x, pos.y, pos.z))
        print(string.format("Actual Vel : %5.2f %5.2f %5.2f  ", actualVel.x, actualVel.y, actualVel.z))
        print(string.format("Target Vel : %5.2f %5.2f %5.2f  ", targetVel.x, targetVel.y, targetVel.z))
        print(string.format("Des. Thrust: %5.2f %5.2f %5.2f  ", desiredThrust.x, desiredThrust.y, desiredThrust.z))
        print(string.format("Base Thrust: %5.2f | Err: %5.2f ", baseThrust, speedError))
        print(string.format("Pitch Err  : %6.3f | Cmd: %6.3f  ", pitchErr, pitchCmd))
        print(string.format("Yaw Err    : %6.3f | Cmd: %6.3f  ", yawErr, yawCmd))
        print(string.format("\nEngines Output:                 "))
        print(string.format("Top: %2d  | Bottom: %2d         ", tThrust, bThrust))
        print(string.format("Left: %2d | Right: %2d          ", lThrust, rThrust))

        if not isGpsGlitch then
            lastOrigin = truePos
            lastOriginTime = now
        end
    end

    lastTime = now
    if os.clock() <= now then
        sleep(0.05)
    end

    end
end

local lastCakeTime = 0

local function feedEngines()
    if #barrels == 0 or #portableEngines == 0 then return end

    local now = os.epoch("utc")

    if lastCakeTime > 0 and now - lastCakeTime < 270000 then return end

    for _, barrelName in ipairs(barrels) do
        local b = peripheral.wrap(barrelName)
        if b and b.list then
            local items = b.list()
            for slot, item in pairs(items) do
                for _, engineName in ipairs(portableEngines) do

                    local pushed = b.pushItems(engineName, slot, 1)
                    if pushed > 0 then
                        lastCakeTime = os.epoch("utc")
                        print("Fed fuel to engine " .. engineName)
                        return
                    end
                end
            end
        end
    end
end

local function refuelLoop()
    while true do
        refuelEngines()
        feedEngines()
        sleep(1.0)
    end
end

parallel.waitForAny(mainFlightLoop, refuelLoop)
