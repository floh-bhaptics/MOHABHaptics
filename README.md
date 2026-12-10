# MOHABHaptics — bHaptics Mod for Medal of Honor: Above and Beyond

Adds haptic feedback for [bHaptics](https://www.bhaptics.com) devices (TactSuit, arms, TactVisor) to the VR game **Medal of Honor: Above and Beyond**. Built as a UE4SS Lua mod.

**This mod is based entirely on [Astienth's original mod](https://github.com/Astienth/MedalOfHonorAAB_bHaptics_ProVolver).** Finding the right hooks in the game was the bulk of the work, and all hooks and effects here are his. This version only changes how the mod talks to bHaptics: there is no separate server or injector any more. You start the game normally and the mod loads by itself.

☕ If you'd like to support Astien: https://www.buymeacoffee.com/astienth4

## Requirements

- [bHaptics Player](https://www.bhaptics.com/setup) installed
- **UE4SS v3.0.1** (see installation below)

---

## Installation

### Step 1 — Remove the old version (if installed)

If you used the older version of this mod (with `MOHAB_Bhaptics.bat` and the Python server), `Install.bat` in step 3 detects it and moves its files to a backup folder for you.

### Step 2 — Install UE4SS

Download **[UE4SS v3.0.1](https://github.com/UE4SS-RE/RE-UE4SS/releases/download/v3.0.1/UE4SS_v3.0.1.zip)** and extract the contents of the zip directly into your game's `Win64` folder:

```
<Steam>\steamapps\common\respawn-entertainment-medal-of-honor-above-and-beyond\Mohab\Binaries\Win64\
```

If you are unsure where the game is located, right-click it in Steam and go to "Manage" → "Browse local files". You should end up with `dwmapi.dll`, `UE4SS.dll` and a `Mods` folder next to `Mohab-Win64-Shipping.exe`.

### Step 3 — Install the mod

Download **[MedalOfHonorAAB_bhaptics_LUA.zip](https://github.com/floh-bhaptics/MedalOfHonorAAB_bhaptics_LUA/releases/latest/download/MedalOfHonorAAB_bhaptics_LUA.zip)** and extract it anywhere. Then run **`Install.bat`**.

The installer will:
- Locate the game automatically in the default Steam paths, or ask you for the path
- Offer to move the files of the old server-based version out of the way
- Verify that UE4SS is installed
- Copy the mod files into `Mods\MOHABHaptics\Scripts\`
- Add `MOHABHaptics : 1` to `Mods\mods.txt`

If you don't want to run a batch file, you can do these steps manually.

### Step 4 — Verify

Launch the game normally. If your suit plays a short heartbeat shortly after the game starts, the mod is connected. The game hooks become active once you are in a level. `Win64\UE4SS.log` shows lines like `[MOHABHaptics] Registered ... new hooks`.

---

## Supported effects

- Directional damage
- Death and low-health heartbeat
- Healing (syringe)
- Landing after jumps
- Helmet on / off
- Weapon recoil (one- and two-handed, scoped weapons, mounted guns)
- Reloading, bolts, slides, grenade pins
- Explosions (grenades, destructibles)
- Vehicles: ski, sled, planes, tanks

ProTube (ForceTube) support from the original mod is not included yet.

---

## Troubleshooting

**No haptic feedback at all**
- Make sure the bHaptics Player is installed and your devices show up in it.
- Check `Win64\UE4SS.log` for lines starting with `[MOHABHaptics]`.

**Heartbeat on startup does not play**
- The mod may not have loaded. Make sure `MOHABHaptics : 1` is in `Win64\Mods\mods.txt` — re-running `Install.bat` adds it.
- Make sure the old version of the mod is fully removed (no `bhaptics_protube_hook.exe` and no `Mods\Bhaptics` folder).

**Turning the mod off**
- Rename `Win64\dwmapi.dll` to `dwmapi.dll.off` to disable UE4SS completely, or set `MOHABHaptics : 0` in `mods.txt`.

---

## Building

Open `MOHABHaptics.sln` in Visual Studio and build the `Deploy|x64` configuration. This runs `build\deploy.ps1`, which
- copies `scripts\main.lua` and the DLLs into the game's `Mods\MOHABHaptics\Scripts\` folder (path set in `GameWin64` in the `.vcxproj`)
- adds the mod to `mods.txt` if needed
- creates `release\MedalOfHonorAAB_bhaptics_LUA.zip`

---

## Credits

- **Astienth** — original mod, all hooks and haptic effects: https://github.com/Astienth/MedalOfHonorAAB_bHaptics_ProVolver
- Built with [UE4SS](https://github.com/UE4SS-RE/RE-UE4SS) and the [bHaptics SDK](https://www.bhaptics.com/develop).
