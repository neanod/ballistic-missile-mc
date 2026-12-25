let CHUNK_POS = Java.loadClass('net.minecraft.world.level.ChunkPos');

let shipLoadedChunks = {};

let scannedShips = {};
let currentShipChunks = {};
let shipPositions = {};

ServerEvents.tick(event => {
    const server = event.server;

    function hasAdvancedComputer(subLevel) {
        try {
            let plot = subLevel.getPlot();
            let mcLevel = subLevel.getLevel();
            let minChunk = plot.getChunkMin();
            let maxChunk = plot.getChunkMax();
            
            let foundBlockEntities = 0;
            
            for (let cx = minChunk.x; cx <= maxChunk.x; cx++) {
                for (let cz = minChunk.z; cz <= maxChunk.z; cz++) {
                    let chunk = mcLevel.getChunk(cx, cz);
                    if (!chunk) continue;
                    
                    let blockEntities = chunk.getBlockEntities();
                    let iterator = blockEntities.values().iterator();
                    while (iterator.hasNext()) {
                        let blockEntity = iterator.next();
                        let blockId = String(blockEntity.getBlockState().getBlock().getIdLocation());
                        if (blockId === "computercraft:computer_advanced") {
                            return true;
                        }
                        foundBlockEntities++;
                    }
                }
            }
            return false;
        } catch(e) {
            console.error(`[ShipLoader] Error checking computer: ${e}`);
            return false;
        }
    }

    currentShipChunks = {};
    server.getAllLevels().forEach(level => {
        let container = null;
        try {
            container = level.sable$getPlotContainer();
        } catch(e) {
            console.error(`[ShipLoader] Failed to get SABLE_CONTAINER: ${e}`);
            return;
        }
        if (!container) return;

        let dimension = level.dimension.toString();
        if (shipLoadedChunks[dimension] === undefined) shipLoadedChunks[dimension] = [];
        let toAdd = [];

        let subLevels;
        try {
            subLevels = container.getAllSubLevels();
        } catch(e) {
            console.error(`[ShipLoader] Failed to get sub levels: ${e}`);
            return;
        }

        subLevels.forEach(subLevel => {
            try {
                let shipId = String(subLevel.getRuntimeId());
                
                if (scannedShips[shipId] === undefined || scannedShips[shipId] === null) {
                    scannedShips[shipId] = hasAdvancedComputer(subLevel);
                }
                
                if (!scannedShips[shipId]) return;

                let x = 0, z = 0;
                let pose = subLevel.lastNetworkedPose();
                if (pose) {
                    try { x = pose.x(); z = pose.z(); } catch(e) {
                        try { x = pose.position().x(); z = pose.position().z(); } catch(e) {
                            try { x = pose.translation().x(); z = pose.translation().z(); } catch(e) {
                                try { x = pose.x; z = pose.z; } catch(e) {
                                    try { x = pose.getTranslation().x(); z = pose.getTranslation().z(); } catch(e) {}
                                }
                            }
                        }
                    }
                }

                if (isNaN(x) || isNaN(z) || Math.abs(x) > 2000000 || Math.abs(z) > 2000000) return;

                let speed = 0;
                let vx = 0;
                let vz = 0;
                let lastPos = shipPositions[shipId];
                if (lastPos) {
                    let dx = x - lastPos.x;
                    let dz = z - lastPos.z;
                    vx = dx / 0.05;
                    vz = dz / 0.05;
                    speed = Math.sqrt(vx*vx + vz*vz);
                }
                shipPositions[shipId] = {x: x, z: z, speed: speed};

                let samplePoints = [[x, z]];
                if (speed > 0.5) {
                    let maxLead = 192.0;
                    for (let tAhead of [0.10, 0.20, 0.30]) {
                        let lx = Math.max(-maxLead, Math.min(maxLead, vx * tAhead));
                        let lz = Math.max(-maxLead, Math.min(maxLead, vz * tAhead));
                        samplePoints.push([x + lx, z + lz]);
                    }
                }
                let wantedSet = {};
                for (let pt of samplePoints) {
                    let pcx = Math.floor(pt[0] / 16);
                    let pcz = Math.floor(pt[1] / 16);
                    for (let dx = -2; dx <= 2; dx++) {
                        for (let dz = -2; dz <= 2; dz++) {
                            wantedSet[(pcx + dx) + "," + (pcz + dz)] = [pcx + dx, pcz + dz];
                        }
                    }
                }
                for (let chunkKey in wantedSet) {
                    let cx = wantedSet[chunkKey][0];
                    let cz = wantedSet[chunkKey][1];
                    currentShipChunks[chunkKey] = true;
                    if (!shipLoadedChunks[dimension].includes(chunkKey)) {
                        let forced = false;
                        try {
                            let chunkPos = new CHUNK_POS(cx, cz);
                            if (level.getForcedChunks().contains(chunkPos.toLong())) forced = true;
                        } catch(e) {}
                        if (!forced) {
                            toAdd.push({cx: cx, cz: cz, key: chunkKey});
                            shipLoadedChunks[dimension].push(chunkKey);
                        }
                    }
                }
            } catch(error) {
                console.error(`[ShipLoader] Critical loop error: ${error}`);
            }
        });

        let toRemove = [];
        let newLoadedChunks = [];
        for (let chunkKey of shipLoadedChunks[dimension]) {
            if (!currentShipChunks[chunkKey]) {
                let parts = chunkKey.split(',');
                let cx = parseInt(parts[0]);
                let cz = parseInt(parts[1]);
                toRemove.push({cx: cx, cz: cz});
            } else {
                newLoadedChunks.push(chunkKey);
            }
        }
        
        shipLoadedChunks[dimension] = newLoadedChunks;

        for (let c of toAdd) {
            level.setChunkForced(c.cx, c.cz, true);
        }
        for (let c of toRemove) {
            level.setChunkForced(c.cx, c.cz, false);
        }
    });
});

ServerEvents.commandRegistry(event => {
    const { commands: Commands, arguments: Arguments } = event;
    
    event.register(
        Commands.literal('shiploader')
        .requires(src => src.hasPermission(2))
        .executes(ctx => {
            let dim = ctx.source.level.dimension.toString();
            let chunks = shipLoadedChunks[dim] || [];
            ctx.source.sendSuccess(Text.of(`Currently tracking ${chunks.length} ship chunks in ${dim}: ${chunks.join(', ')}`), false);
            return 1;
        })
        .then(Commands.literal('debug').executes(ctx => {
            try {
                let container = ctx.source.level.sable$getPlotContainer();
                if (!container) {
                    ctx.source.sendSuccess(Text.of(`[ShipLoader] No container found for this dimension.`), false);
                    return 1;
                }
                
                let count = container.getAllSubLevels().size();
                ctx.source.sendSuccess(Text.of(`[ShipLoader Debug] Found ${count} SubLevels actively existing in this dimension.`), false);
                
                let lines = [];
                container.getAllSubLevels().forEach(subLevel => {
                    let id = String(subLevel.getRuntimeId());
                    let hasComp = scannedShips[id];
                    let pos = shipPositions[id];
                    if (pos) {
                        lines.push(`- Ship ${id} [Computer=${hasComp}]: Pos=(${Math.round(pos.x)}, ${Math.round(pos.z)}), Speed=${pos.speed.toFixed(2)} b/s`);
                    } else {
                        lines.push(`- Ship ${id} [Computer=${hasComp}]: Pos=Unknown`);
                    }
                });
                ctx.source.sendSuccess(Text.of(`[ShipLoader Debug] Ship Data:\n` + lines.join('\n')), false);
                return 1;
            } catch(e) {
                ctx.source.sendSuccess(Text.of(`[ShipLoader Debug] Error: ${e}`), false);
            }
            return 1;
        }))
    );
});
