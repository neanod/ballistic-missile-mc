local config = require("guidance_config")

local guidance = {}


function guidance.calculate(targetDir, vecs, dt, state)
    if dt <= 0 then dt = 0.01 end


    local local_z = targetDir:dot(vecs.forward)
    local local_y = targetDir:dot(vecs.up)
    local local_x = targetDir:dot(vecs.right)



    local perp = math.sqrt(local_x * local_x + local_y * local_y)
    local angle = math.atan2(perp, local_z)
    local pitchErr, yawErr
    if perp > 1e-4 then
        pitchErr = angle * (local_y / perp)
        yawErr   = angle * (local_x / perp)
    else
        pitchErr = (local_z < 0) and math.pi or 0
        yawErr   = 0
    end



    local pitchRate = 0
    local yawRate = 0

    if state.lastForward then
        local deltaForward = vecs.forward - state.lastForward
        pitchRate = deltaForward:dot(vecs.up) / dt
        yawRate   = deltaForward:dot(vecs.right) / dt

        state.rawPitchRate = pitchRate
        state.rawYawRate = yawRate


        if config.MaxRotationRate then
            if math.abs(pitchRate) > config.MaxRotationRate then
                pitchRate = (state.pitchRates and #state.pitchRates > 0) and state.pitchRates[#state.pitchRates] or 0
            end
            if math.abs(yawRate) > config.MaxRotationRate then
                yawRate = (state.yawRates and #state.yawRates > 0) and state.yawRates[#state.yawRates] or 0
            end
        end
    end
    state.lastForward = vecs.forward


    state.pitchRates = state.pitchRates or {}
    state.yawRates = state.yawRates or {}

    table.insert(state.pitchRates, pitchRate)
    if #state.pitchRates > (config.D_WindowSize or 3) then table.remove(state.pitchRates, 1) end

    table.insert(state.yawRates, yawRate)
    if #state.yawRates > (config.D_WindowSize or 3) then table.remove(state.yawRates, 1) end

    local avgPitchRate = 0
    for _, v in ipairs(state.pitchRates) do avgPitchRate = avgPitchRate + v end
    avgPitchRate = avgPitchRate / #state.pitchRates

    local avgYawRate = 0
    for _, v in ipairs(state.yawRates) do avgYawRate = avgYawRate + v end
    avgYawRate = avgYawRate / #state.yawRates



    local pitchCmd = (config.P_Pitch * pitchErr) - (config.D_Pitch * avgPitchRate)
    local yawCmd   = (config.P_Yaw * yawErr) - (config.D_Yaw * avgYawRate)


    state.lastPitchErr = pitchErr
    state.lastYawErr   = yawErr

    return pitchCmd, yawCmd, pitchErr, yawErr
end

return guidance
