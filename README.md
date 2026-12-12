# ROB RUSH - hub

Client-side hub for **ROB RUSH** (place `106029229464386` / `134478737307892`).
Single-file Lua, Rayfield Gen2 menu. Written against the place dump, so the
remotes, prompt names and tags are the ones the game actually uses.

## Load

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/ntn11225566-star/robrush-hub/main/RobRush.lua"))()
```

If that throws `attempt to call a nil value` on line 1, the fetch came back
empty (raw.githubusercontent rate-limits, and most executors return `nil` from
`HttpGet` instead of erroring). Use the retry loader:

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/ntn11225566-star/robrush-hub/main/loader.lua"))()
```

`INSERT` toggles the menu, `END` unloads.

## Features

### ESP (Visuals)

Player box, name, health bar, distance, role, weapon, tracer, skeleton, chams.

**Wall check** decides how every element is drawn. Colour comes from the
player's role: **red = criminal**, **blue = police**, **white = civilian**.
Visibility changes weight, not hue, so the role stays readable at a glance:

| | visible | behind a wall |
|---|---|---|
| alpha | 0 (solid) | 0.55 (faint) |
| box / tracer / bones | 2 px | 1 px |
| name | 14 px | 13 px |
| chams outline | solid | faint |

Every character is excluded from the ray filter, so another player standing in
front of your target is not counted as cover - only the map is. Checks are
staggered to one per player per 150 ms and only run for players already on
screen. Needs the executor's `Drawing` library; without it the ESP silently
does nothing instead of erroring.

Refresh rate is a slider (10-60 Hz) and there is a max-distance cut-off.

### Silent aim (Aim)

Hooks `__namecall` on `RobRushWeapons.Combat` and rewrites the target inside
`Combat:FireServer("shoot", hit, pos, instance, carHit)`. The game still does
its own ammo, cooldown, recoil, muzzle flash and sound - only the target is
swapped. The camera never moves, so nothing looks off in third person.

- **FOV** up to 360 degrees, i.e. no angle limit at all.
- **Target bone** Head / Torso / Legs / Random. The part is passed straight
  into the packet, so the server's own damage model treats it as a headshot.
- **Auto shoot** sends the shoot packet itself at the configured rate whenever a
  target is valid. It never touches your mouse - no `mouse1click`, no
  `VirtualUser`, nothing the game or your cursor can see.
- **Wallbang** ignores geometry when picking a target.
- **Vehicles** aims at players sitting in cars. A seated player is wrapped in
  the car hull, so the game converts the shot into car space and lets `CarHit`
  re-cast it through the hull. That tuple (`carHit`, argument 5) is rebuilt for
  the new target - leaving the old one in place is why a passenger used to be
  unhittable.
- **Party check** skips your party only (`RRParty` attribute, the same id the
  game's own `partyOf()` reads). It is not a team filter: a criminal can still
  shoot another criminal, only cops are protected from cops.
- **Skip fellow cops** stops the aim from locking onto Police while you are
  Police. Whether a bullet hurts them is decided server side.
- **Target priority** crosshair angle or nearest.

### No spread / no recoil (Combat)

Patches the `GunFeel` module table itself. `CombatClient` holds the same table
through `require`, so the game's own shot math is what changes - no packet
forgery, nothing to desync.

- **No spread** sets `GunFeel.SPREAD_EASE = 0`, which zeroes the random cone in
  `computeShot`. The weapon's own pellet pattern (shotgun spread, etc.) is kept.
- **No recoil** replaces `recoilStep`, `kickStep`, `pointKick`, `pointStep` and
  `bodyKick` with constants, so camera pitch/yaw kick, fov punch, roll and
  crosshair jump all stop.

Both restore the original functions exactly when switched off or on unload.

### Hitbox expander (Combat)

Scales every other player's parts up on your client (1x-10x). The client's own
shot raycast runs against those replicas, so a bigger box means easier hits -
silent aim lands on it too. Sizes are cached and restored exactly when you turn
it off or unload, so nothing stays inflated. Re-applied every 0.5 s to catch
respawns. Server-side hitboxes are untouched; this only changes what your
client aims at.

### Rapid fire / damage multiplier (Combat)

The shoot packet carries no damage value - the server computes it from the
weapon's `Config` and the part that was hit. The only real lever is sending more
shots, so this does two things at once:

- divides `Config[weapon].rr.cd`, the cooldown that gates the game's own fire
  loop (and updates `rpm` to match), raising the actual rate of fire
- sends the shoot packet N times per trigger pull

Delay `0 ms` puts the whole burst in the same frame, which is the strongest and
the most obvious. Off at 1x.

### Reload (Combat)

- **Auto reload** sends the game's own `Combat:FireServer("reload")` as soon as
  the equipped mag hits the threshold.
- **Fast reload** divides every weapon's `reloadTime` (and the shotgun shell
  `preTime`/`castTime`/`postTime`) by the multiplier.
- **Instant reload** drives those same numbers to the floor instead. It is a
  small value rather than `0` because the HUD divides by `reloadTime` for its
  progress bar.

The server owns the real ammo count: it writes `RRMag_N` back and the client
mirrors it, so a reload the server refuses simply reverts the HUD.

### Anti aim (Combat)

Turns your character every frame without moving it. Fake yaw does **not** beat
the game's own `AimAssist` - it targets
`HumanoidRootPart.Position + Vector3.new(0, 0.6, 0)`, a point on the yaw axis,
so rotating around it shifts that point by exactly zero.

What it does beat is the hit point. Every shooter builds `hitPos` from your
part world positions on **their** client, so spinning the body makes `Head`,
`UpperTorso` and limbs orbit the root every frame and the position they resolve
is stale by the time the packet lands. Same reason it wrecks manual aim.

- **Yaw** steady spin, **Jitter** random flick, **Static** 180 degrees.
- The root **position is written back identical** - only rotation changes.
  `RRACGuardClient` is a position check, and a moved root is what trips it.
- `Humanoid.AutoRotate` is turned off while it runs and restored on unload, so
  the engine does not fight the spin.

Honest limit: the server still resolves the shot from the `hitInstance` the
shooter puts in the packet. Anti aim makes them miss more, it does not make you
immune.

### Vehicle speed (Combat)

`CarPhysics` runs entirely on the driving client: `CarClient` does
`sim = CarPhysics.new(model, data)` and then `sim:step(dt, input)` every frame,
which writes `chassis.Force.Force` and `chassis.Torque.Torque` itself. Top speed
is a local number, not a server one.

`step` reads two fields off `sim.p` (built by `CarPhysics.derive`):

- `p.vTop` - feeds `1 - (v / p.vTop)^2.2`, the term that fades acceleration out
  at top speed.
- `p.a0` - the raw acceleration scale.

Both are multiplied, so the car pulls harder **and** keeps pulling past its
stock limit. `step` is wrapped rather than `derive`, so cars that already exist
when the hub loads are covered too.

The base is captured once per sim and re-read whenever the game re-derives on
an `RRUp_*` upgrade attribute. A multiplier written back onto an already scaled
value would compound every frame, and turning the feature off restores the
original numbers.

### Collision and platform (Misc)

Four toggles that look separate but are two primitives.

**Noclip** walks every `BasePart` under your character and writes
`CanCollide = false`. This is a client-local change: it stops your own client
from resolving collisions, which is all noclip means. Nothing about it appears
in a hit packet, so there is nothing for the server to validate. The original
values are cached, so turning it off puts back what was there (including parts
the game had already set false) rather than blanket `true`.

**Noclip car too** runs the same strip over the car model `CarHit.carOf`
returns for your root, so a seated player passes through the hull with you.

**Ground follow** exists because `CanCollide = false` also frees you from the
floor: with noclip on you sink through the map. A downward raycast finds the
surface under you and the root is written back to `hit.Y + HipHeight +
rootYSize/2` - the same ground offset the game's own rig uses (`groundOffset` in
`RobRushCharacter`). Vertical velocity is zeroed on the same frame or the
humanoid and the snap fight. No hit means no write, so stepping over a void
leaves you falling instead of teleporting you to 0.

**Platform** is a real anchored part, invisible, spawned under you. Height is
latched once when you turn it on - `Platform follows me` only decides whether
the disc travels with you horizontally; tracking Y as well would just glue you
to it. Noclip makes the anchored part useless for holding you (your own
collision is off), so there is a one-way code catch: inside the 6x6 footprint,
above the disc last frame, below it now, still descending - snap to the top.
Jumping up is untouched, which is what lets you get off it.

Honest limit: this is client-side physics. The server does not simulate your
car, so it will not correct it - but other players see whatever your client
replicates, and a car moving faster than `Vmax` is visible to everyone.

### Auto loot (Loot)

Walks `CollectionService` tags `RRLootNode` and `RRPickup`, and for each node in
range drives the game's own prompt - `<node>.RRLootPromptAt.RRLootPrompt` - so
the container opens and the loot is taken through the same path a player would.
**Blink to node** teleports you in, takes, and teleports you back, so you never
walk. Nodes are on a 3 s cooldown so it does not spam.

### Instant interaction (Loot)

Every `ProximityPrompt` in the world becomes:

- `MaxActivationDistance` = your slider (10-500 m), so you can use it from range
- `RequiresLineOfSight` = false, so walls do not matter
- `HoldDuration` = 0, so no hold bar

That covers doors, shops, storage, trunks, stashes and the reward chest. The
**Arrest nearest criminal** button blinks to the target, fires its `RRArrest`
prompt, and blinks back.

### Misc

Fullbright, walk speed, jump power.

## Notes

- Rayfield Gen2 is fetched at runtime from `https://sirius.menu/gen2`, so the
  interface stays current without a rebuild. If it fails to load the hub runs
  headless on its defaults instead of erroring.
- `Drawing`-based ESP needs an executor that exposes `Drawing` (Synapse,
  Wave, Delta, Solara and friends). Highlight chams work without it.
- Silent aim needs a working `__namecall` hook. If the executor blocks it the
  hub says so once and keeps running.

## Test

```bash
npm install fengari-node-cli luaparse
NODE_PATH=./node_modules PATH=./node_modules/.bin:$PATH python test/run.py
```

`test/mock.lua` fakes the Roblox API surface the hub touches and asserts the
pure parts: shoot-packet rewrite (single + pellet list + passthrough), prompt
scan, loot take, render pass with no `Drawing`, and that a missing hook fails
soft. Expected output ends with `all checks passed`.

The collision section covers the parts that are easy to get wrong: noclip
restoring the *original* `CanCollide` rather than `true`, ground follow with and
without a raycast hit, the platform latching its height at enable time, and the
one-way catch letting you jump off but not fall through.

