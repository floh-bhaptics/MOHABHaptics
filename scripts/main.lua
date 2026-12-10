-- MOHABHaptics
-- UE4SS Lua mod for Medal of Honor: Above and Beyond (Unreal Engine VR)
-- Triggers haptic feedback on bHaptics devices via bhaptics_wrapper.dll
--
-- All hooks and effect choices come from Astienth's original mod
-- (https://github.com/Astienth/MedalOfHonorAAB_bHaptics_ProVolver).
-- This version talks to the bHaptics SDK directly instead of sending UDP
-- messages to a separate Python server, and it registers the hooks only once
-- the game has loaded the blueprints, so no manual injection is needed.

local APP_ID  = "6b1a406f5c3a8e8a51f14c50"
local API_KEY = "IwflT4WrtR7q62Duav2x"

local MOD_VERSION      = "1.0.0"  -- keep in sync with the release tag (v1.0.0)
local MOD_TAG          = "[MOHABHaptics] "
local POLL_INTERVAL_MS = 2000   -- how often we look for the player / newly loaded blueprints
local HEARTBEAT_MS     = 1000   -- low-health heartbeat interval
local DEBUG            = false  -- true: log player detection, hook registration and explosion distances

-- Explosions (grenades, destructibles) that don't damage the player are felt up to
-- EXPLOSION_RADIUS away. The intensity fades linearly from EXPLOSION_MAX_INTENSITY
-- right next to the player to EXPLOSION_MIN_INTENSITY at the edge of the radius.
-- Explosions that do damage are handled by the damage hook instead.
local EXPLOSION_RADIUS        = 2500   -- Unreal units (cm) = 25 m
local EXPLOSION_MAX_INTENSITY = 1.0
local EXPLOSION_MIN_INTENSITY = 0.3

local function Log(msg)
    print(MOD_TAG .. tostring(msg) .. "\n")
end

local function Debug(msg)
    if DEBUG then Log(msg) end
end

-- ─── State ────────────────────────────────────────────────────────────────────

local playerCharacter = nil     -- BP_VRPlayerCharacter_C instance, refreshed by the poll loop
local lowHealth       = false
local offhandScope    = false
local kismetMath      = nil

-- ─── Load wrapper ─────────────────────────────────────────────────────────────

local ok, bhaptics = pcall(require, "bhaptics_wrapper")
if not ok then
    Log("ERROR: Could not load bhaptics_wrapper.dll")
    Log(tostring(bhaptics))
    return
end

-- ─── bHaptics play helpers ────────────────────────────────────────────────────
-- Astien's server skipped a plain event while the same event was still playing,
-- but always played events sent with parameters. We keep that behaviour so the
-- effects feel the same as in the original mod.

local function Play(eventName)
    if bhaptics.is_playing_by_event_id(eventName) then return end
    local reqId = bhaptics.play(eventName)
    if reqId < 0 then
        Log("play() failed for pattern: " .. tostring(eventName))
    end
end

local function PlayParam(eventName, intensity, duration, angleX, offsetY)
    angleX = (angleX or 0) % 360
    local reqId = bhaptics.play_param(eventName, 0, intensity or 1.0, duration or 1.0, angleX, offsetY or 0.0)
    if reqId < 0 then
        Log("play_param() failed for pattern: " .. tostring(eventName))
    end
end

-- Effect(name)                                     -> plain event
-- Effect(name, intensity, duration, angleX, offsetY) -> event with parameters
local function Effect(eventName, intensity, duration, angleX, offsetY)
    if intensity == nil then
        Play(eventName)
    else
        PlayParam(eventName, intensity, duration, angleX, offsetY)
    end
end

-- ProTube (ForceTube) support from the original mod is not ported yet.
-- The calls stay in place with Astien's values, so adding it to the wrapper
-- later only means filling in this function.
--   kick   power
--   shoot  kickPower, rumblePower, durationMs
--   rumble power, durationMs (power 0..1 in the original: "rumble.0.125.100")
local function Protube(method, ...)
end

-- ─── Connect to bHaptics Player ───────────────────────────────────────────────

local function OnConnected()
    Log("Connected.")
    ExecuteWithDelay(500, function() Play("HeartBeat") end)
end

if bhaptics.is_player_installed() and not bhaptics.is_player_running() then
    Log("bHaptics Player not running — launching...")
    bhaptics.launch_player(true)
    ExecuteWithDelay(3000, function()
        local initOk, initErr = bhaptics.registry_and_init(API_KEY, APP_ID, "{}")
        if not initOk then
            Log("Init failed: " .. tostring(initErr))
            return
        end
        OnConnected()
    end)
else
    local initOk, initErr = bhaptics.registry_and_init(API_KEY, APP_ID, "{}")
    if not initOk then
        Log("ERROR: " .. tostring(initErr))
        return
    end
    OnConnected()
end

-- ─── Combined effects ─────────────────────────────────────────────────────────

local function RecoilBoth()
    Effect("RecoilArm_R")
    Effect("RecoilVest_R")
    Effect("RecoilArm_L")
    Effect("RecoilVest_L")
end

local function RecoilHand(rightHanded)
    if rightHanded then
        Effect("RecoilArm_R")
        Effect("RecoilVest_R")
    else
        Effect("RecoilArm_L")
        Effect("RecoilVest_L")
    end
end

-- Reload, bolts, slides, grenade pins
local function RecoilSoft()
    Effect("RecoilArm_R",  0.6, 1, 180, 0)
    Effect("RecoilArm_L",  0.6, 1, 180, 0)
    Effect("RecoilVest_R", 0.6, 1, 180, 0)
    Effect("RecoilVest_L", 0.6, 1, 180, 0)
end

local function VehicleImpact()
    Effect("RecoilArm_R")
    Effect("RecoilArm_L")
    Effect("Impact")
    Effect("ShotVisor")
end

local function VehicleJumpStart()
    Effect("OnJump", 0.75, 1, 180, 0)
end

local function VehicleJumpLand()
    Effect("RecoilArm_R",   0.6,  1, 180, 0)
    Effect("RecoilArm_L",   0.6,  1, 180, 0)
    Effect("LandAfterJump", 0.75, 1, 180, 0)
    Effect("ShotVisor",     0.5,  1, 180, 0)
end

local function HeartBeat()
    Play("HeartBeat")
end

local function DeathHeartbeat()
    Effect("Death")
    Effect("ExplosionFace")
    HeartBeat()
    ExecuteWithDelay(400,  HeartBeat)
    ExecuteWithDelay(800,  HeartBeat)
    ExecuteWithDelay(1400, HeartBeat)
    ExecuteWithDelay(2200, HeartBeat)
    ExecuteWithDelay(3400, HeartBeat)
end

-- ─── Direction helpers ────────────────────────────────────────────────────────

local function KismetMath()
    if kismetMath == nil or not kismetMath:IsValid() then
        kismetMath = StaticFindObject("/Script/Engine.Default__KismetMathLibrary")
    end
    return kismetMath
end

-- Returns the bHaptics angle (0..360) of the source relative to where the player faces.
local function VestRotation(playerObj, sourceLocation)
    local km = KismetMath()
    local playerLocation = playerObj.RootComponent:K2_GetComponentLocation()
    local playerRotation = playerObj.RootComponent:K2_GetComponentRotation()
    local delta = km:NormalizedDeltaRotator(km:FindLookAtRotation(playerLocation, sourceLocation), playerRotation)
    return (360 - delta.Yaw) % 360
end

-- Copies X/Y/Z out of whatever UE4SS hands us (struct userdata or table)
local function ToVector(v)
    return { X = v.X, Y = v.Y, Z = v.Z }
end

local function Distance(a, b)
    local dx, dy, dz = a.X - b.X, a.Y - b.Y, a.Z - b.Z
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

local function ExplosionCheck(originParam, source)
    source = source or "explosion"
    if originParam == nil then
        Effect("ExplosionFace", 0.4, 1, 180, 0)
        Effect("Impact",        0.4, 1, 180, 0)
        return
    end
    if playerCharacter == nil or not playerCharacter:IsValid() then return end

    -- Each step is logged separately on failure, because UE4SS errors
    -- don't always carry a readable message.
    local step = "read origin"
    local ran, err = pcall(function()
        local origin = ToVector(originParam)
        step = "player location"
        local playerLocation = ToVector(playerCharacter.RootComponent:K2_GetComponentLocation())
        step = "distance"
        local dist = Distance(playerLocation, origin)
        if dist > EXPLOSION_RADIUS then
            Debug(string.format("%s at %.0f units - too far, ignored", source, dist))
            return
        end
        local intensity = EXPLOSION_MAX_INTENSITY
            - (EXPLOSION_MAX_INTENSITY - EXPLOSION_MIN_INTENSITY) * (dist / EXPLOSION_RADIUS)
        Debug(string.format("%s at %.0f units, intensity %.2f", source, dist, intensity))
        step = "direction"
        local angleOk, angle = pcall(VestRotation, playerCharacter, origin)
        if not angleOk then angle = 180 end
        Effect("ExplosionFace", intensity, 1, angle, 0)
        -- Fixed angle on purpose: Impact is a ground rumble in the lower back,
        -- away from all the front effects, and shouldn't turn with the explosion.
        Effect("Impact",        intensity, 1, 180, 0)
    end)
    if not ran then
        Log("ExplosionCheck failed at step '" .. step .. "': " .. type(err) .. " " .. tostring(err))
    end
end

-- ─── Hook callbacks ───────────────────────────────────────────────────────────

local function OnTookDamage(Context, Damage, Instigator, DamageCauser)
    local ran, angle = pcall(function()
        local player = Context:get().PlayerCharacter
        local causer = DamageCauser:get()
        return VestRotation(player, causer.RootComponent:K2_GetComponentLocation())
    end)
    if ran then
        Effect("Impact", 1, 1, angle, 0)
    else
        Effect("Impact")
    end
    Effect("ExplosionFace")
end

local function OnSyringeUsed()          Effect("Heal") end
local function OnLowHealthActivate()    lowHealth = true end
local function OnLowHealthDeactivate()  lowHealth = false end

local function OnDeath()
    lowHealth = false
    DeathHeartbeat()
end

local function OnLanded()               Effect("LandAfterJump") end
local function OnHelmet()               Effect("ShotVisor", 0.5, 1, 180, 0) end

local function OnWeaponFired(Context)
    local weapon = Context:get()
    local twoHands = {}
    local ran = pcall(function() weapon:IsOffhandStabilizing(twoHands) end)
    if ran and twoHands.OffhandStabilizing then
        RecoilBoth()
    else
        RecoilHand(weapon.IsRightHanded)
    end
    Protube("kick", 255)
end

local function OnWeaponReload()
    RecoilSoft()
    Protube("rumble", 0.125, 100)
end

local function OnScopeOffhandAttach()   offhandScope = true end
local function OnScopeOffhandReleased() offhandScope = false end

local function OnScopedWeaponFired(Context)
    if offhandScope then
        Effect("RecoilArm_R")
        Effect("RecoilArm_L")
        Effect("RecoilVest_L")
        Effect("RecoilVest_R")
        return
    end
    RecoilHand(Context:get().IsRightHanded)
    Protube("shoot", 255, 255, 400)
end

local function OnDestructibleExplosion(Context, Origin)
    local ran, origin = pcall(function() return Origin:get() end)
    if not ran or origin == nil then
        Log("OnExplosion: could not read Origin (" .. type(origin) .. ")")
        return
    end
    ExplosionCheck(origin, "Destructible explosion")
end

-- The original mod played every grenade explosion in the level at full strength.
-- Now it uses the grenade's position for distance and direction, and only falls
-- back to the old non-directional effect if the position can't be read.
local function OnGrenadeExplode(Context)
    local ran, location = pcall(function() return Context:get():K2_GetActorLocation() end)
    if not ran or location == nil then
        Debug("Grenade explosion: position unknown (" .. type(location) .. "), playing without direction")
        ExplosionCheck(nil)
        return
    end
    ExplosionCheck(location, "Grenade explosion")
end

local function OnMountedGunFeedback()
    RecoilBoth()
    Protube("kick", 255)
end

local function OnGrenadePinPulled()
    RecoilSoft()
end

local function OnWeaponAction()          -- bolts, slides, magazines
    RecoilSoft()
    Protube("rumble", 0.125, 100)
end

local function OnVehicleFire()
    RecoilBoth()
end

-- ─── Hook list ────────────────────────────────────────────────────────────────
-- Paths exactly as in Astien's mod. Each hook is registered as soon as its
-- blueprint class is loaded; vehicle hooks only appear in their levels.

local HOOKS = {
    -- Player
    { "/Game/R6/Core/VR/BP_VRPlayerCharacterHealthAndDamageComponent.BP_VRPlayerCharacterHealthAndDamageComponent_C:TookDamage", OnTookDamage },
    { "/Game/R6/Core/Placeables/BP_HealthSyringe.BP_HealthSyringe_C:SyringeUsed",                          OnSyringeUsed },
    { "/Game/R6/Core/VR/BP_VRPlayerCharacter.BP_VRPlayerCharacter_C:LowHealthEvent_Activate",               OnLowHealthActivate },
    { "/Game/R6/Core/VR/BP_VRPlayerCharacter.BP_VRPlayerCharacter_C:LowHealthEvent_Deactivate",             OnLowHealthDeactivate },
    { "/Game/R6/Core/VR/BP_VRPlayerCharacter.BP_VRPlayerCharacter_C:DeathEffect_Activate",                  OnDeath },
    { "/Game/R6/Core/VR/BP_VRPlayerCharacter.BP_VRPlayerCharacter_C:OnLanded",                              OnLanded },
    { "/Game/R6/Core/VR/BP_VRPlayerCharacter.BP_VRPlayerCharacter_C:AttachHelmet",                          OnHelmet },
    { "/Game/R6/Core/VR/BP_VRPlayerCharacter.BP_VRPlayerCharacter_C:DetachHelmet",                          OnHelmet },

    -- Weapons
    { "/Game/R6/Core/Weapons/BP_WeaponBase.BP_WeaponBase_C:ProjectileFired",                                OnWeaponFired },
    { "/Game/R6/Core/Weapons/BP_WeaponBase.BP_WeaponBase_C:Reload",                                         OnWeaponReload },
    { "/Game/R6/Core/Weapons/BP_ScopedWeapon.BP_ScopedWeapon_C:Offhand_Attach",                             OnScopeOffhandAttach },
    { "/Game/R6/Core/Weapons/BP_ScopedWeapon.BP_ScopedWeapon_C:Offhand_Released",                           OnScopeOffhandReleased },
    { "/Game/R6/Core/Weapons/BP_ScopedWeapon.BP_ScopedWeapon_C:ProjectileFired",                            OnScopedWeaponFired },
    { "/Game/R6/Core/Weapons/MountedWeaponry/BP_MountedGun_Base.BP_MountedGun_Base_C:HapticFeedbackEvent",  OnMountedGunFeedback },
    { "/Game/R6/Weapons/BP_Weapon_GrenadePin_Base.BP_Weapon_GrenadePin_Base_C:z_OnPulled",                  OnGrenadePinPulled },
    { "/Game/R6/Weapons/BP_Weapon_Pistol_Slide.BP_Weapon_Pistol_Slide_C:OnRelease",                         OnWeaponAction },
    { "/Game/R6/Weapons/BP_Weapon_Rifle_Bolt.BP_Weapon_Rifle_Bolt_C:OnRelease",                             OnWeaponAction },
    { "/Game/R6/Weapons/BP_Weapon_Rifle_MagazineLoaded.BP_Weapon_Rifle_MagazineLoaded_C:PlayerPulledBolt",  OnWeaponAction },
    { "/Game/R6/Weapons/BP_Weapon_Rifle_MagazineLoaded.BP_Weapon_Rifle_MagazineLoaded_C:ReplenishAmmo",     OnWeaponAction },
    { "/Game/R6/Weapons/M1903_SniperRifle/BP_M1903_SniperRifle_Bolt.BP_M1903_SniperRifle_Bolt_C:OnRelease", OnWeaponAction },

    -- Explosions
    { "/Game/R6/Core/Placeables/Destructibles/BP_DestructibleActor.BP_DestructibleActor_C:OnExplosion",     OnDestructibleExplosion },
    { "/Game/R6/Core/Projectiles/BP_GrenadeExplosionBase.BP_GrenadeExplosionBase_C:Explode",                OnGrenadeExplode },

    -- Vehicles: ski
    { "/Game/R6/Core/Skiing/BP_PC_Ski.BP_PC_Ski_C:ApplyCollisionDamage",                                    VehicleImpact },
    { "/Game/R6/Core/Skiing/BP_PC_Ski.BP_PC_Ski_C:StartJump",                                               VehicleJumpStart },
    { "/Game/R6/Core/Skiing/BP_PC_Ski.BP_PC_Ski_C:JumpComplete",                                            VehicleJumpLand },
    -- Vehicles: sled
    { "/Game/R6/Core/Skiing/Sledding/BP_PC_Sled.BP_PC_Sled_C:ApplyCollisionDamage",                         VehicleImpact },
    { "/Game/R6/Core/Skiing/Sledding/BP_PC_Sled.BP_PC_Sled_C:StartJump",                                    VehicleJumpStart },
    { "/Game/R6/Core/Skiing/Sledding/BP_PC_Sled.BP_PC_Sled_C:JumpComplete",                                 VehicleJumpLand },
    -- Vehicles: planes
    { "/Game/R6/Core/Vehicles/Planes/BP_PLane_PlaneBase.BP_Plane_PlaneBase_C:ReceiveAnyDamage",             VehicleImpact },
    { "/Game/R6/Core/Vehicles/Planes/BP_PLane_PlaneBase.BP_Plane_PlaneBase_C:FireEvent",                    OnVehicleFire },
    -- Vehicles: tanks
    { "/Game/R6/Core/Vehicles/Tanks/BP_TrackedVeh_Base.BP_TrackedVeh_Base_C:FireMainCannon",                OnVehicleFire },
    { "/Game/R6/Core/Vehicles/Tanks/BP_TrackedVeh_Base.BP_TrackedVeh_Base_C:CriticalHitEvents",             VehicleImpact },
}

-- ─── Deferred hook registration ───────────────────────────────────────────────
-- Nothing is hooked at startup. A poll loop waits until the player character
-- exists, then registers every hook whose blueprint class is loaded. Classes
-- that load later (vehicles, level-specific weapons) are picked up on a later
-- pass. If a class gets reloaded at a new address, its hooks are registered
-- again on the new class.

local registered = {}   -- path -> { pre, post, classAddr }
local failed     = {}   -- path -> classAddr at the time registration failed

local function ClassPath(funcPath)
    return funcPath:match("^(.-):")
end

local function ObjectAddress(obj)
    local ran, addr = pcall(function() return obj:GetAddress() end)
    if ran and addr ~= nil then return addr end
    return 1   -- unknown: treat the class as unchanged
end

local function RegisterAvailableHooks()
    local added = 0
    for _, entry in ipairs(HOOKS) do
        local path, callback = entry[1], entry[2]
        local cls = StaticFindObject(ClassPath(path))
        if cls ~= nil and cls:IsValid() then
            local addr = ObjectAddress(cls)
            local reg = registered[path]
            if reg ~= nil and reg.classAddr ~= addr then
                Debug("Class reloaded, registering hook again: " .. path)
                registered[path] = nil
                reg = nil
            end
            if reg == nil and failed[path] ~= addr then
                local ran, pre, post = pcall(RegisterHook, path, callback)
                if ran then
                    registered[path] = { pre = pre, post = post, classAddr = addr }
                    failed[path] = nil
                    added = added + 1
                else
                    failed[path] = addr
                    Log("Hook failed: " .. path .. " (" .. tostring(pre) .. ")")
                end
            end
        end
    end
    if added > 0 then
        local total = 0
        for _ in pairs(registered) do total = total + 1 end
        Debug("Registered " .. added .. " new hooks (" .. total .. "/" .. #HOOKS .. " active).")
    end
end

local function UpdatePlayer()
    if playerCharacter ~= nil and playerCharacter:IsValid() then return true end

    local player = FindFirstOf("BP_VRPlayerCharacter_C")
    if player ~= nil and player:IsValid() then
        if playerCharacter == nil then Debug("Player character found.") end
        playerCharacter = player
        lowHealth    = false
        offhandScope = false
        return true
    end

    if playerCharacter ~= nil then Debug("Player character gone, waiting for the next one.") end
    playerCharacter = nil
    return false
end

local function PollTick()
    if UpdatePlayer() then
        RegisterAvailableHooks()
    end
end

LoopAsync(POLL_INTERVAL_MS, function()
    ExecuteInGameThread(function()
        local ran, err = pcall(PollTick)
        if not ran then Log("Poll failed: " .. tostring(err)) end
    end)
    return false
end)

-- ─── Low-health heartbeat ─────────────────────────────────────────────────────

LoopAsync(HEARTBEAT_MS, function()
    if lowHealth then HeartBeat() end
    return false
end)

Log("Version " .. MOD_VERSION .. " loaded" .. (DEBUG and " (debug logging on)" or "") .. ", waiting for the player character...")