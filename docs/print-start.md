# The new print start (fix 34)

Fix 34 changes the order in which `START_PRINT` homes, heats and probes. It is the most invasive
fix of this repository, because every print goes through it. This page explains what happens now,
why, how to tune it and how to turn it off.

**In short:** the tool that prints first is picked up at once, waits 2 mm above the bed while the
chamber and the bed heat, and then probes the bed itself. T0 is only used if the print starts
with it.

> **Clear the bed before every print.** The bed comes up to 2 mm below the nozzle in the middle of
> the plate, right after homing. The vendor's start also raised the bed (to Z 7), so a forgotten
> part was in the way before too, but now it is hit earlier and in the middle.

## The order, step by step

| | Vendor, with fix 10 | With fix 34 |
|---|---|---|
| 1 | Bed heater on. The first tool goes to 140 °C in its dock (fix 10) | Bed heater on, unless a chamber has to be waited for |
| 2 | T0 heats to 140 °C | Home X, Y and Z (the bed goes to the bottom endstop once) |
| 3 | Home, pick up T0, wipe it, home Z | Pick up the first tool, check that it is there |
| 4 | Wait for the bed, let it heat through | Tool to the middle of the plate, bed up to 2 mm below it |
| 5 | | Wait for the chamber, then heat the bed and let it heat through |
| 6 | | Bed down to Z 10, tool to the brush, nozzle to 140 °C, wipe |
| 7 | Probe the bed with T0 | Probe the bed with the first tool |
| 8 | Put T0 back, pick up the first tool | |
| 9 | Nozzle to print temperature, purge line, print | The same |

### With and without a heated chamber

OrcaSlicer sends `M191 S<temp>` before `START_PRINT`. In the vendor's macro that held up everything
until the chamber was warm. Now `M191` at that moment only turns the chamber heater on and
remembers the target; `START_PRINT` does the waiting, in step 5.

| | Chamber heated | No chamber heating |
|---|---|---|
| Homing, tool pickup, bed up | while the chamber heats | while the bed heats |
| Bed heater on | when the chamber is at its target | at once |
| Why | chamber and bed at full power together draw a long power peak | nothing to wait for |

`M191` waits as before when it is sent during a print, outside a print, or with fix 34 turned off.

### When the tool doesn't wait over the bed

The bed doesn't come up to the tool in step 4 when

- the bed is already within 5 °C of its target, such as right after another print, or
- the bed target is below 40 °C.

The rest of the new order still applies: the first tool homes and probes.

## Why any tool can probe the bed

The vendor always probed with T0, but the calibration already knows what the other tools would
measure. A tool's Z offset in `saved_variables.cfg` (`t1_offset`, `t2_offset`, `t3_offset`) is the
height at which that tool touches the bed, minus the height at which T0 does. Both are measured in
the middle of the plate with the same load cell that measures the mesh. So for every point:

```
mesh measured by T2  =  mesh measured by T0  +  Z offset of T2
```

`START_PRINT` takes that offset off again. It lowers Klipper's Z coordinate by the offset before the
mesh and puts it back afterwards (macro `_Z_FRAME`, with `SET_KINEMATIC_POSITION`; nothing moves).
The stored mesh is therefore the one T0 would have measured, and the tool offsets work on it as
before, also after tool changes and in Fluidd's mesh view.

What this means for the first layer:

- **First tool:** the offset is taken off while probing and added again while printing, so an error
  in it cancels out. The first layer of this tool is right even if the offsets have drifted.
- **Other tools:** they rely on the difference between their offset and the first tool's. If their
  first layer is too high or too low, calibrate the offsets (fix 27).

Z homes only once, at the start. The mesh and the print use the same zero, so if something expands
while the bed heats, that is in the mesh. X and Y are not corrected while probing: the offsets there
are a few tenths of a millimeter, which makes no difference to a mesh.

## When a tool isn't picked up

The print stops with

```
START_PRINT: T2 was not picked up, print stopped
```

or, when the saved tool is right but the sensors on the carriage disagree, with

```
START_PRINT: the sensors don't see T2 locked (sensor_b False, Hall 3000, must be 3450-4700), print stopped
```

The second check is needed for a tool that was already mounted. After a Hall sensor error the vendor's
macro resets its own error flag, and the saved tool is still the right one, so only the sensors
show the fault. The limits are the vendor's.

The check comes right after the tool change, before the bed comes up and before anything is probed.
The vendor's macro paused at a failed pickup, but a pause doesn't stop a macro that is running:
the rest of `START_PRINT` went on and probed the bed without a nozzle. Put the tools back in their
docks and start the print again. Heaters that were on go off after the idle timeout of 10 minutes
(fix 02).

## Settings

All in `macros.cfg`. A change in the file needs a Klipper restart.

| Setting | Where | Default | Meaning |
|---|---|---|---|
| `variable_bed_heat_z` | `[gcode_macro START_PRINT]` | `2.0` | Distance between nozzle and bed while heating, in mm. **0 turns fix 34 off** |
| `variable_seconds_per_degree` | `[gcode_macro _BED_SETTLE]` | `3.0` | Time the bed gets to heat through (fix 10) |

`variable_chamber_wait` is not a setting: `M191` leaves its target there for `START_PRINT`.

**To go back to the old start** without removing the fix, set the distance to 0. Until the next
Klipper restart, from the console:

```
SET_GCODE_VARIABLE MACRO=START_PRINT VARIABLE=bed_heat_z VALUE=0
```

That restores the whole old order: T0 homes and probes, the bed heats at once, and `M191` waits by
itself. Don't go much below 2 mm: the plate bends and rises a little while it heats.

## Good to know

- **The slicer needs no changes.** Fix 34 uses the `START_PRINT` line of OrcaSlicer's WonderMaker
  profiles (`INITIAL_TOOL`, `BED`, `EXTRUDER`). The slot mapping is respected: if a slot is mapped to
  another tool, that tool is picked up and probes.
- **Start G-code without `START_PRINT`:** don't use `M191` with it while fix 34 is on. Nothing
  would then wait for the chamber.
- **A chamber that is too hot** is not waited for. The vendor's `M191` also waited for it to cool
  down to the target.
- **T0 stays in its dock** during a print that doesn't use it.
- **Leveling from the touchscreen and `G28`** are unchanged and use T0.

## First print after installing

Stay with the printer and check:

1. The bed goes all the way down once, at the start, and not again before probing.
2. The right tool is picked up, and the bed stops just below it without touching.
3. With a heated chamber, the bed heater stays off until the chamber is warm.
4. The tool on the carriage does the probing.
5. The first layer looks right, first with the first tool, then with the others.

If something is wrong, use the emergency stop, set `bed_heat_z` to 0 as shown above and open an
issue with the tool, the step and `klippy.log`.

## How it was tested

- **Simulated:** all macros, the vendor's included, run through a small Klipper stand-in that follows
  the homed axes, the mounted tool, Z, the heaters and the mesh height. Cases: every tool as first
  tool, with and without chamber, warm bed, bed off, remapped slots, a failed pickup, a Hall sensor
  error, `sensor_b` open. The three faults stop the print. In the other cases every tool gave T0's
  mesh, and with the distance at 0 the commands are identical to those without the fix.
- **On the printer:** this version has printed on a real ZR Ultra-S, with the first tool
  probing the bed. The sensor check was added after that print.

## The macros

| Macro | Does |
|---|---|
| `START_PRINT` | The order above |
| `_FIRST_TOOL_CHECK` | Stops the print if the first tool isn't mounted or the sensors don't see it locked |
| `_CHAMBER_WAIT` | Waits for the chamber, unless its heater was turned off meanwhile |
| `_Z_FRAME` | Shifts the Z coordinate for probing, without moving |
| `M191` | Before `START_PRINT`: starts the chamber heater only. Otherwise waits |
