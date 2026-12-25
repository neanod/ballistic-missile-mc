# Ballistic Missile MC

ComputerCraft-based ballistic missile guidance and flight control for Minecraft (NeoForge 1.21.1, Create / Create Big Cannons / Create Propulsion / Sable / Simulated).

## Contents
- `rocket_pc/code/` — onboard Lua flight controller, 3D great-circle guidance, vector math, custom GPS client, and encrypted telemetry/command link.
- `jericho1_6_ballistic_12.nbt` — 12-thruster sail-less ballistic airframe (`4` differential control thrusters + `8` staged boosters, `12` fluid vessels holding `144,000 mB` turpentine, `40` `he_shell` warheads with `impact_fuze`, forward `simulated:optical_sensor` at 16-block range).
- `kubejs/ship_loader.js` — synchronous ray-corridor chunk loader for high-speed sub-levels.

## Flight Profile
1. `ASCENT` — vertical climb using the 4 control thrusters (`y + 35`).
2. `BOOST` — all 12 thrusters pushing toward a high apex (`4,200` altitude) at ~`538 b/s` cruise.
3. `TERMINAL` — full-power augmented proportional navigation (`N = 4.8`) diving steeply onto the target at ~`510 b/s`.

## Tested Performance
- Minimum effective ballistic range: ~`1,000 m`
- Tested maximum range: `25 km` (`5.45 m` miss, `83 s` flight)
- Typical accuracy at `4 km`: `0.65 - 1.88 m` miss (`86.6° - 87.5°` dive)
- Silo launch verified from a `34`-block-deep `9x9` obsidian shaft (`1.55 m` miss at `2.8 km`)
- Recommended salvo size: `1` for surface targets, `2-3` for hardened bunkers, `4-6` for area targets
