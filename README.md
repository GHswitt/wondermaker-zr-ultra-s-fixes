# WonderMaker ZR Ultra-S: fixes and improvements

Fixes for bugs in the vendor's Klipper configuration of the **WonderMaker ZR Ultra-S** (4-tool
changer, Klipper host `TM-T1`), a few improvements, and the findings of a full review of the
configuration. All patches were made against the vendor firmware **System 1.1.13**
(image `KLP_IMG_WM_ZRU_V1.0.26`). On other versions the installer checks every patch before it
changes anything.

Every fix is available in three forms:

- as a **patch file** in [`patches/`](patches/), to apply one fix by hand;
- as the **whole config file** with all fixes applied, in [`config/`](config/);
- through **[`install.sh`](install.sh)**, which installs or removes all fixes together.

Two exceptions: fix 20 is a systemd file that you install by hand, and fix 09 has a second, optional
patch for a Klipper module.

> Not affiliated with WonderMaker. Use at your own risk. These changes modify the vendor's
> macros for tool changes, pause/resume and heaters. Back up first (see below), and watch the
> first prints after installing.

## Contents

| Path | What |
|---|---|
| [`patches/`](patches/) | One patch per fix, numbered in the order they build on each other |
| [`config/`](config/) | The resulting config files (vendor files with all fixes, plus six new files); `moonraker.conf` only has fix 33 |
| [`klipper/extras/zr_case_light.py`](klipper/extras/zr_case_light.py) | Klipper module for the case light (fix 07) |
| [`klipper/patches/09-runout-message.patch`](klipper/patches/09-runout-message.patch) | Patch for the vendor's `filament_switch_sensor.py` (fix 09) |
| [`system/99-zr-case-light.rules`](system/99-zr-case-light.rules) | udev rule for the case light (fix 07) |
| [`system/klipper.service.d/zr-wait-can0.conf`](system/klipper.service.d/zr-wait-can0.conf) | systemd override: Klipper starts at boot without the vendor touchscreen program (fix 20) |
| [`docs/print-start.md`](docs/print-start.md) | The new print start of fix 34 in detail: order, settings, how to turn it off |
| [`helixscreen/plugins/spare-tool/`](helixscreen/plugins/spare-tool/) | [HelixScreen plugin](#helixscreen-plugin-spare-tools) to choose spare tools on the touchscreen (for fix 09) |
| [`install.sh`](install.sh) | Install or remove all fixes over SSH |
| [`backup-zr.sh`](backup-zr.sh) | Back up the printer to your PC over SSH |
| [`tools/zr-remote-screen.py`](tools/zr-remote-screen.py) | Show and operate the printer's touchscreen from your PC |
| [`tools/translate-messages.py`](tools/translate-messages.py) | [Show the vendor's Chinese console messages in English](#tool-vendor-messages-in-english) |

## Requirements

- A PC with **bash, ssh, curl and patch**. On Windows, use **Git Bash** (comes with
  [Git for Windows](https://git-scm.com/download/win)); it has all of these. Linux and macOS have
  them already.
- **SSH key login** to the printer. The printer's user is `t13dp`; the vendor's factory password
  (login and `sudo`) is `TM88888`. Copy your public key once, entering that password:

  ```bash
  ssh-copy-id t13dp@<printer-ip>
  ssh t13dp@<printer-ip> true      # must now work without a password
  ```

  The scripts use `sudo` on the printer with the factory password. If you changed it, set
  `ZR_SUDO_PASS=<password>` before running them.
- The printer idle: the scripts refuse to run while a print is running or paused.

## 1. Back up the printer first

[`backup-zr.sh`](backup-zr.sh) copies everything needed to restore the printer's software into a
folder on your PC: `backups/zr-<date>-<time>/` next to the script.

```bash
./backup-zr.sh <printer-ip>            # normal backup, about 100 MB, 1-2 minutes
./backup-zr.sh <printer-ip> --full     # also raw partition images and the root filesystem
```

| Option | Effect |
|---|---|
| `HOST` (required) | The printer's IP address or host name |
| `--full` | Adds raw images of all partitions before the root filesystem (boot loader, kernel, recovery) and `rootfs.tar.gz`. For disaster recovery; 10-20 minutes and about 2 GB |
| `--gcodes` | Includes your print files |
| `--force` | Runs even while printing (not recommended: the printer does the compression) |
| `--dest DIR` | Writes to `DIR` instead of `backups/` |

A normal backup contains:

- `home.tar.gz`: the printer user's home: `printer_data` (config, saved variables, Moonraker
  database, logs), `TM_T1` (touchscreen program and factory settings), `klipper` including the
  vendor's compiled modules, `moonraker`, the Python environments, the MCU firmware images;
- `system.tar.gz`: `/etc`, `/root` (the printer's serial number, UUID and MAC files),
  `/usr/local`;
- `moonraker-db.bkp`: a consistent copy of the Moonraker database (print history, Fluidd
  settings);
- `info/`: versions, installed packages, partition table, checksums of the vendor binaries;
- `SHA256SUMS` and `RESTORE.txt`, which explains how to restore single parts or everything.

The script checks each archive after the download.

## 2. Install or remove all fixes

```bash
./install.sh <printer-ip>              # install all fixes
./install.sh <printer-ip> --remove     # remove them again
```

Options: `--yes` skips the confirmation prompt. `--no-restart` skips the restart of Moonraker and
Klipper; the changes then take effect at the next restart.

What the installer does:

1. Checks SSH, `sudo`, the print state and the firmware version.
2. Downloads `printer.cfg`, `macros.cfg`, `change_macros.cfg`, `change_extruder.cfg`,
   `moonraker.conf` and the Klipper module `filament_switch_sensor.py`, and applies all patches to
   the local copies. If any patch doesn't apply, it stops, and nothing on the printer has changed.
   When removing, it reverses the patches in reverse order.
3. Shows which files change and asks before writing.
4. Keeps the current files on the printer in `~/zr-fixes-backup/<date>-<time>/`, and on your PC
   in `work/`.
5. Uploads the changed and new config files (`case_light.cfg`, `tool_swap.cfg`,
   `led_status.cfg`, `z_adjust.cfg`, `extruder_cal.cfg`, `tool_offsets.cfg`) and
   `zr-fixes-version.txt` with the installed version, installs `zr_case_light.py` into
   `~/klipper/klippy/extras/` and the udev rule into `/etc/udev/rules.d/`, and patches
   `filament_switch_sensor.py` in the same `extras` folder. When removing, it deletes the added
   files and restores the vendor's module.
6. Restarts Moonraker if `moonraker.conf` changed (fix 33), then Klipper, and waits until Klipper
   reports `ready`.

Your calibration is untouched: the SAVE_CONFIG block of `printer.cfg` (input shaper, PID, probe
offset, meshes), `saved_variables.cfg` (tool offsets, dock positions) and the CAN UUIDs in
`wm_zru_*.cfg`.

**To update to a newer version of this repository,** remove the fixes with the version that
installed them, then install the new ones:

```bash
bash install.sh <printer-ip> --remove
git pull
./install.sh <printer-ip>
```

Already pulled? The installer then stops, changes nothing and shows the commands to go back to the
old version for the removal. Everything installed before version 2 is `v1` (`git checkout v1`, or
[download it](https://github.com/GHswitt/wondermaker-zr-ultra-s-fixes/tree/v1)). Version 3
(2026-12-22) changed fixes 02 and 28; what was installed with version 2 is `v2`
([download it](https://github.com/GHswitt/wondermaker-zr-ultra-s-fixes/tree/v2)). Version 4
(2026-12-23) changed fix 01; what was installed with version 3 is `v3`
([download it](https://github.com/GHswitt/wondermaker-zr-ultra-s-fixes/tree/v3)).

All or nothing on purpose: the installer has no per-fix selection. To pick single fixes, apply
their patches by hand (next section).

Every change is marked with a `zr-fixes:` comment, so `grep -n zr-fixes *.cfg` in the
config folder shows what was changed.

### After "Restore Factory Settings" or a firmware update

The touchscreen's **Restore Factory Settings** copies 16 vendor files back from
`~/TM_T1/factory_settings/` (including `macros.cfg`, `change_macros.cfg`,
`change_extruder.cfg`) and replaces the main part of `printer.cfg` with a vendor template. It
keeps only the SAVE_CONFIG block. A firmware update may do the same. Either one undoes the
fixes: run `./install.sh <printer-ip>` again. If a firmware update changed the vendor files, a
patch may no longer apply; the installer then stops without changing anything.

## 3. Applying single fixes by hand

Each patch applies with `patch -p1` in the printer's config folder. On the printer:

```bash
cd ~/printer_data/config
patch -p1 --dry-run < 01-tool-change-return.patch   # check first
patch -p1 < 01-tool-change-return.patch
```

Then restart Klipper (`RESTART` in the console, or `sudo systemctl restart klipper` for fix 07;
fix 33 also needs `sudo systemctl restart moonraker`). To
take a patch out again: `patch -p1 -R < <file>`, with the same file you applied. `patch` may leave
a `macros.cfg.orig` behind; you can delete it.

Most patches apply alone to the vendor files. These need earlier ones, because they change the
same lines:

| Patch | Needs |
|---|---|
| 09 tool swap / spare tool | 03, 07 |
| 11 LED status colors | 03, 07, 09 |
| 12 load/unload | 03, 07, 09, 11 |
| 14 print end | 03, 07, 09, 11 |
| 26 insert keeps the tool | 03, 07, 09, 11, 12 |
| 28 purge | 03, 07, 09, 11, 12 |
| 29 LED refresh | 03, 07, 09, 11 |
| 30 RESUME return | 03, 07, 09 |
| 32 bed down to Z 200 | 03, 07, 09, 11, 14 |
| 33 chamber light power device | 07 |
| 34 print start with the first tool | 03, 07, 09, 10, 11, 14, 24, 32 |

The files in [`config/`](config/) are the vendor files with all patches applied. Use them to
read the result or to compare with your files. Don't copy `printer.cfg` over yours: this copy
has no SAVE_CONFIG block, and that block holds your printer's calibration.

Fix 07 (case light) needs the module and the udev rule as well:

```bash
scp klipper/extras/zr_case_light.py t13dp@<printer-ip>:klipper/klippy/extras/
scp system/99-zr-case-light.rules t13dp@<printer-ip>:/tmp/
ssh t13dp@<printer-ip> 'sudo install -m 644 /tmp/99-zr-case-light.rules /etc/udev/rules.d/ && sudo udevadm control --reload-rules'
```

The rule takes effect at the next boot. For this boot, run `echo 76 | sudo tee
/sys/class/gpio/export` if `/sys/class/gpio/gpio76` doesn't exist yet, then `sudo chown t13dp
/sys/class/gpio/gpio76/direction /sys/class/gpio/gpio76/value`.

The second patch of fix 09 (runout message) goes into Klipper's `extras` folder and needs a restart
of the Klipper service:

```bash
cd ~/klipper/klippy/extras
patch -p1 < 09-runout-message.patch
sudo systemctl restart klipper
```

## The fixes

| # | Fix | Kind | Files |
|---|---|---|---|
| 01 | [Tool change returns at the slicer's speed](#01-tool-change-returns-at-the-slicers-speed) | bug | `change_macros.cfg` |
| 02 | [Heater safety: idle timeout, open thermistor](#02-heater-safety-idle-timeout-open-thermistor) | bug, safety | `printer.cfg` |
| 03 | [RESUME primes the retracted filament](#03-resume-primes-the-retracted-filament) | bug | `macros.cfg` |
| 04 | [Mainboard fan kick-start, 70 %](#04-mainboard-fan-kick-start-70-) | bug | `printer.cfg` |
| 06 | [Gentler tool lock motor](#06-gentler-tool-lock-motor) | reliability | `change_extruder.cfg` |
| 07 | [Case light commands, light on after power-on](#07-case-light-commands-light-on-after-power-on) | feature | `case_light.cfg`, `printer.cfg`, module, udev rule |
| 09 | [Tool swap during a pause, spare tool on runout](#09-tool-swap-during-a-pause-spare-tool-on-runout) | feature | `macros.cfg`, `printer.cfg`, `tool_swap.cfg`, Klipper module `filament_switch_sensor.py` |
| 10 | [Print start: preheat the first tool, let the bed heat through](#10-print-start-preheat-the-first-tool-let-the-bed-heat-through) | speed, first layer | `macros.cfg` |
| 11 | [Toolhead LED status colors](#11-toolhead-led-status-colors) | feature | `led_status.cfg`, `macros.cfg`, `printer.cfg`, `tool_swap.cfg` |
| 12 | [Load/unload any tool, outside the bed](#12-loadunload-any-tool-outside-the-bed) | feature, bug | `led_status.cfg` |
| 14 | [Print end: once per print, callable from the slicer, bed drops 50 mm](#14-print-end-once-per-print-callable-from-the-slicer-bed-drops-50-mm) | bug, comfort | `macros.cfg` |
| 16 | [Calibration: leveling homes Z, Z offset with T0](#16-calibration-leveling-homes-z-z-offset-with-t0) | bug | `macros.cfg` |
| 20 | [Klipper starts at boot without the vendor touchscreen program](#20-klipper-starts-at-boot-without-the-vendor-touchscreen-program) | only for another screen program | systemd override (not in `install.sh`) |
| 24 | [Z adjustment stays with its tool, safe "Save Z offset"](#24-z-adjustment-stays-with-its-tool-safe-save-z-offset) | bug | `z_adjust.cfg`, `macros.cfg`, `printer.cfg` |
| 25 | [Guided extruder test](#25-guided-extruder-test) | feature | `extruder_cal.cfg`, `printer.cfg` |
| 26 | [Pushing filament in keeps the tool mounted](#26-pushing-filament-in-keeps-the-tool-mounted) | comfort | `led_status.cfg` |
| 27 | [Stricter tool offset calibration](#27-stricter-tool-offset-calibration) | feature | `tool_offsets.cfg`, `printer.cfg` |
| 28 | [Purge beside the bed](#28-purge-beside-the-bed) | feature, for HelixScreen | `led_status.cfg` |
| 29 | [The active tool turns green again](#29-the-active-tool-turns-green-again) | bug | `led_status.cfg` |
| 30 | [RESUME returns across, then straight down](#30-resume-returns-across-then-straight-down) | print quality | `macros.cfg` |
| 31 | [Z stepper current 1.0 A against ZRU-C013](#31-z-stepper-current-10-a-against-zru-c013) | reliability | `printer.cfg` |
| 32 | [Bed down to Z 200 after a print](#32-bed-down-to-z-200-after-a-print) | comfort | `macros.cfg` |
| 33 | [Chamber light from Fluidd and OrcaSlicer](#33-chamber-light-from-fluidd-and-orcaslicer) | feature | `case_light.cfg`, `moonraker.conf` |
| 34 | [Print start with the first tool](#34-print-start-with-the-first-tool) | speed, first layer, safety | `macros.cfg` |

The gaps are fixes of version 1 that are now part of another one:

| Version 1 | 05 | 08 | 13, 17 | 15 | 18 | 19 | 21 | 22, 23 |
|---|---|---|---|---|---|---|---|---|
| now in | 02 | 14 | 12 | 11 | 07 | 10 | 16 | 09 |

### 01 Tool change returns at the slicer's speed

**Problem.** The vendor's `_CHANGING_TOOL` macro tests `printer_state` and `save_position`, but
never defines them. So the `SAVE_GCODE_STATE` / `RESTORE_GCODE_STATE` pair around a tool change
never runs. After each change the slicer's first move inherits the macro's last feed rate,
`F800` (13 mm/s), instead of the slicer's travel speed. On a print with 413 tool changes that
added about 44 minutes.

**Fix.** Defines both variables. A new macro `_CHANGE_TOOL_RETURN` restores the saved position,
only once per change (also after the vendor's automatic retry) and only after a successful lock.
After a failed change the head stays at the docks, and the vendor's retry or pause runs as before.
The saved state can't restore the feed rate: the macro raises Z at `F800` before saving it. So
`_CHANGING_TOOL` reads the slicer's feed rate when the change starts and sets it again after
lowering Z. Versions 1 to 3 lacked this part: the return to the print was fast, but the slicer's
next moves without `F` still ran at 13 mm/s
([#4](https://github.com/GHswitt/wondermaker-zr-ultra-s-fixes/issues/4)).

### 02 Heater safety: idle timeout, open thermistor

**Idle timeout, problem.** `[idle_timeout]` switched off only the four hotends. A bed or chamber
heater switched on outside a print (manual preheat, aborted start) stayed on indefinitely.

**Fix.** After the 10-minute idle timeout the bed (`M140 S0`) and the chamber heater are
switched off as well, except while a print is paused. During a pause both stay on with no time
limit, so the print stays stuck to the bed. `RESUME` reheats the bed but not the chamber. The
chamber heater is switched off only if the printer has one (`[heater_generic chamber]`, from
`zru-s.cfg`).

**An older `[idle_timeout]`.** The patch is made for the `[idle_timeout]` of System 1.1.13, which a
fresh install and Restore Factory Settings write. A printer updated from an older firmware may
still have the older version, which turns the hotends off with `M104 T{i} S0`
(`grep -n "M104 T{i} S0" printer.cfg` in the config folder finds it). Fix 02 then doesn't apply,
and the installer stops without changing anything. Replace that line with the lines of 1.1.13,
then install:

```
        {% if i == 0 %}
            SET_HEATER_TEMPERATURE HEATER=extruder TARGET=0
        {% else %}
            SET_HEATER_TEMPERATURE HEATER=extruder{i} TARGET=0
        {% endif %}
```

This is worth doing without the fixes too: the vendor's `M104` maps `T` through the slot mapping,
so after the slots were remapped, the old line can miss a hotend.

**Open thermistor, problem.** `min_temp: -100` on the four hotends and the bed. An open (broken or
unplugged) thermistor reads about -99.6 °C, inside that range. Only `verify_heater` noticed it: on
a cold start after up to 30 s at full power.

**Fix.** `min_temp: 0`: Klipper shuts down at once when a sensor reads below 0 °C. Side effect:
Klipper refuses to start in a room below freezing. The chamber keeps the vendor's
`min_temp: -20`, which already catches an open sensor.

### 03 RESUME primes the retracted filament

**Problem.** `RESUME` retracts 2 mm before wiping the nozzle, but never pushes the filament
back: `RESTORE_GCODE_STATE` restores the E coordinate, not the filament itself. Every resumed
print started 2 mm of filament short, roughly 60 mm of missing line at the resume point.

**Fix.** After returning to the print position, `RESUME` pushes the same 2 mm back. This runs
inside its own `SAVE_GCODE_STATE` / `RESTORE_GCODE_STATE`, so the slicer's E position and
extrusion mode stay unchanged.

### 04 Mainboard fan: kick-start, 70 %

**Problem.** `[controller_fan motherboard_fan]` had `max_power: 0.5` and no `fan_speed`, so the
fan ran at 0.5, equal to `max_power`. Klipper kick-starts a fan only when the requested speed is
below `max_power`, so this fan started at 50 % without a kick. Meanwhile the Z stepper driver
(TMC2209) logged its over-temperature warning (`otpw`, chip above 120 °C) up to 200 times an
hour during long prints. Shutdown would follow at about 143-150 °C and end the print.

**Fix.** `max_power: 1.0`, `fan_speed: 0.7`, `kick_start_time: 0.5`: half a second at full power
at each start, then 70 %. The fan is a 24 V fan on the 24 V board; 100 % works but is loud.
When the fan runs is unchanged: while a motor is powered or T0 has a target temperature.
Result so far: no `otpw` warnings in the first prints after the change, against about 125 an
hour before. To watch the driver yourself: `DUMP_TMC STEPPER=stepper_z` (look for `otpw` in
`DRV_STATUS`), or count `otpw` lines for `stepper_z` in `klippy.log`.

### 06 Gentler tool lock motor

**Problem.** The motor that turns the tool lock (a small geared stepper, BH-35BYJ26 24 V) was
driven with `accel = 5000`: it reached its full 500 full steps/s in 0.02 s, above the motor's
rated start rate. It sometimes stalled at the start of a LOCK or UNLOCK turn; you hear it whine
without moving. Steps sent during a stall are lost. In `klippy.log` this shows as
`LOCK fail retry` and `UNLOCK TOOL FAILED`. When the retry fails as well, the print pauses with
"Failed to take extruder" (ZRU-T016).

**Fix.** `accel = 500` in `[echelon_stepper trans_stepper]`: the motor ramps up over about 0.2 s,
and every turn starts cleanly. Each lock and unlock takes about 0.2 s longer. If
`UNLOCK TOOL FAILED` still appears, the next step would be `MOVE=250` instead of 150 in `UNLOCK`
(`change_macros.cfg`), and `SPEED=50` if the motor still stalls mid-turn. Neither is part of this
patch.

Side note: the vendor's retry messages are off by one. `retry 1` and `retry 2` always appear
together and mean one thing: the first turn didn't close the lock.

### 07 Case light commands, light on after power-on

The case light hangs on GPIO 76 of the host board. Only the touchscreen program switches it.
This adds three Klipper commands, usable from Fluidd, macros and the slicer:

```
CASE_LIGHT_ON
CASE_LIGHT_OFF
CASE_LIGHT_TOGGLE
```

The light also appears as `output_pin case_light` (status `value`, `SET_PIN PIN=case_light
VALUE=1`), so screen programs that show Klipper's output pins can switch it. Fix 33 adds a switch
for it in Fluidd and OrcaSlicer.

Three parts:

- the module [`zr_case_light.py`](klipper/extras/zr_case_light.py) in `~/klipper/klippy/extras/`;
- the udev rule [`99-zr-case-light.rules`](system/99-zr-case-light.rules). It exports the GPIO
  at boot (otherwise only the vendor touchscreen program does, from its main screen) and hands
  it to the user Klipper runs as (`t13dp`);
- `case_light.cfg` (`[zr_case_light]`), included from `printer.cfg`.

The touchscreen's own light button doesn't learn about changes made from Klipper. A Klipper
update may remove the module: run the installer again.

**On after power-on.** After boot GPIO 76 is not driven, so the light stayed off until someone
pressed the button. With `power_on_state: on` in `case_light.cfg` the module waits for the GPIO
once Klipper is ready (up to 5 minutes; export and the udev rule can come after Klipper's start)
and switches the light on, but only while nothing has switched it since boot. So a Klipper
restart after you switched the light off leaves it off. `power_on_state: off` or `keep` (the
default) leave it dark. This also works without the vendor touchscreen program.

### 09 Tool swap during a pause, spare tool on runout

**Problem.** When a print paused (for example on a filament runout) and you picked up another
tool to continue, `RESUME` reheated every tool to its own pause-time target. The new tool had
been idle, so its target was 0, and the resume failed with "Extrude below minimum temp".

**Fix, part 1: swap by hand during a pause.** `PAUSE` now records the printing tool and the
print position. If another tool is on the carriage at `RESUME`, the print continues with it:

- every slot mapped to the old tool moves to the new one;
- the new tool takes over the old tool's temperature and pressure advance;
- it is purged (30 mm at the vendor's purge spot) and returns with its own offsets.

If you swap back in a later pause, the tool you put away keeps its own slot as long as it has
filament, so a print that uses both slots goes on with the right tools. Its heater stays off until
the slicer's next change to it.

`RESUME` refuses to run with no tool on the carriage or a cold active tool.

**Fix, part 2: spare tool on runout.** Load the same filament into two tools and tell the
printer which one is the spare, before or during the print:

```
SET_SPARE_TOOL T=0 SPARE=1     ; T1 takes over when T0 runs out
SET_SPARE_TOOL T=0 SPARE=-1    ; clear
SET_SPARE_TOOL                 ; list
```

When T0's hub sensor ("tangled") or toolhead sensor (runout) fires, the print doesn't pause.
The printer docks T0, fetches T1, purges and wipes it, and continues at the same spot with T1's
offsets. If T0 is docked at that moment, the next change to it fetches T1 instead. A spare is
used once and is cleared at print end, cancel and Klipper start. Without a spare, or if the
spare's sensors show no filament, the print pauses as before. Once a tool is no longer used,
its sensors are ignored, so you can pull out the empty spool's filament mid-print.

`tool_swap.cfg` is included last and overrides the runout handlers of `hub.cfg`
(`path_0`-`path_3`) and of `extruderN.cfg` (`delayed_pauseN`).

**Runout message.** On a runout the vendor's `filament_switch_sensor.py` says "Click OK, reload
filament until blue light is on, push until resistance is felt, then resume" (`ZRU-M002` for
toolhead 1), also when a spare takes over and there is nothing to reload. The second patch,
[`09-runout-message.patch`](klipper/patches/09-runout-message.patch), changes it to "Toolhead 1 ran
out, switching to spare toolhead 3" in that case. In every other case the vendor's message still
shows. Like the vendor's messages, it counts toolheads from 1. A firmware update may bring the
vendor's file back; that does no harm, and `install.sh` patches it again.

### 10 Print start: preheat the first tool, let the bed heat through

**First tool, problem.** `START_PRINT` homes and probes the bed with T0, and heats the print's
first tool only after the mesh and the tool pickup. If the print starts on T1-T3, `M109` then waits
for a full heat-up of 30-60 s.

**Fix.** Right after the bed starts heating, the print's first tool (through the slot mapping)
heats in its dock to a standby 140 °C (or the print temperature, if that is lower) while T0 homes
and probes. The `M109` after the pickup heats it the rest of the way. Not when the first tool is T0
itself. Only to 140 °C, because the tool waits 2.9-6.1 minutes (median 4.5 over 12 prints here).
Fix 34 replaces this part: the first tool then homes and probes itself.

**Bed, problem.** The bed sensor reaches the target before the plate does, and the plate still bends
while it heats through. The mesh was measured right then.

**Fix.** `START_PRINT` waits before the mesh, 3 seconds for every degree the bed had to heat:

| Bed | Wait |
|---|---|
| 22 → 55 °C | 99 s |
| 20 → 80 °C | 180 s |
| 40 → 55 °C | 45 s |
| already warm | none |

The console shows the time left. 3 s is a starting value, not a measured optimum: change
`variable_seconds_per_degree` in `[gcode_macro _BED_SETTLE]` (`macros.cfg`), or set it to 0 to turn
the wait off. The idea comes from
[ducati1198/WM_Ultra_Vanilla_Klipper](https://github.com/ducati1198/WM_Ultra_Vanilla_Klipper).

### 11 Toolhead LED status colors

The vendor uses each tool's RGB LED only for blue (filament present), red (empty) and off.
`led_status.cfg` adds static colors:

| Color | Meaning |
|---|---|
| orange | filament detected / heating |
| purple | feeding, purging or pulling back |
| blue | loaded |
| red | empty: pull the filament out, or load |
| green | the active tool while printing or paused, if it has filament |

An empty tool stays red even when it is active. That is normal for an empty T0 at every print
start: the printer homes and probes with T0, also when the print doesn't use it (not with fix 34).

Colors are set only when the tool is on the carriage. `PRINT_END` and `CANCEL_PRINT` set the
green tool back to blue or red. After a spare switch (fix 09) the empty tool shows red. The
touchscreen program sends the vendor's `_RGB_LOAD` about 1 s after every tool change; the
redefined `_RGB_LOAD` keeps the active tool green.

`led_status.cfg` is included last and redefines vendor macros (`EXTRUDE_FILAMENT`,
`RETRACT_FILAMENT`, `LOAD_FILAMENT`, `UNLOAD_FILAMENT`, `filament_insert_gcode`,
`_ENABLE_SENSOR`, `_RGB_LOAD`) and the four `filamentN` insert handlers (now one macro
`_FILAMENT_INSERTED`). The vendor code is copied unchanged apart from the LED lines. After a
vendor update, compare the originals with these copies.

**Without the vendor touchscreen program** (another screen program, or the program stopped),
nothing would set the LEDs at startup or when a filament switch changes, because after a tool
change the switches of the docked tools are disabled. `_LED_WATCH` polls the four toolhead filament
switches every 2 seconds (about 1 ms on the host). At Klipper start it sets every LED; afterwards
only the LED of a tool whose switch changed. A color a macro set (orange, purple, red after an
unload) stays until that tool's switch changes. With the vendor program running, both set the same
colors.

Limit: with the touchscreen's Load button, the touchscreen's own `M109` runs first, so heating
shows no orange then.

### 12 Load/unload any tool, outside the bed

`LOAD_FILAMENT` and `UNLOAD_FILAMENT` always used T0 when no `T` was given, and always heated to
220 °C. Now:

- `T` defaults to the tool on the carriage. With no tool mounted they stop with an error.
- A docked tool given with `T` is picked up for the operation, and the carriage is restored
  afterwards (the previous tool, or none).
- `TEMP` defaults to the tool's current target if that is at least 180 °C, else 220 °C. Example:
  `UNLOAD_FILAMENT T=2 TEMP=250` for PETG.
- The extruder motor switched off afterwards is the tool's own. The vendor code switched off the
  previously active one.

**Outside the bed.** The vendor's macros extruded wherever the head stood, usually over the plate.
Now they work where `EXTRUDE_FILAMENT` / `RETRACT_FILAMENT` (the touchscreen's buttons) do.
`LOAD_FILAMENT` purges at X−13 Y80, cools the nozzle to 160 °C with the part fan and wipes it.
`UNLOAD_FILAMENT` pulls back at X−13 Y232. The head moves in X first, then in Y along the edge, so
it never crosses the plate.

**Slower purge.** The vendor purges 100 mm at 10 mm/s after you push filament in, and at 6.7 mm/s
in `LOAD_FILAMENT` and `EXTRUDE_FILAMENT`. That is about 24 and 16 mm³/s at 220 °C, and the
extruder skipped while loading. All three now purge at 4 mm/s (about 10 mm³/s, 25 s).

**Marker for screen programs.** Both versions have the same names, so a screen program can't tell
which one it would run. `_ZR_LOAD_UNLOAD_MOUNTS_TOOL` (in `led_status.cfg`) tells it: the macro only
prints a line when called; what counts is that it exists. HelixScreen's WonderMaker ZR support
([prestonbrown/helixscreen#2311](https://github.com/prestonbrown/helixscreen/pull/2311)) offers
per-tool Load/Unload only when it finds the marker. Without it, that screen still swaps and
parks tools and shows the dock and filament state.

### 14 Print end: once per print, callable from the slicer, bed drops 50 mm

**Problem.** The vendor touchscreen program sends `PRINT_END` after each print; the slicer's end
G-code has it commented out. A print sent without that program (another screen program, a print
started from Fluidd while the vendor program isn't running) never ran `PRINT_END`. Putting it into
the slicer's end G-code didn't work either: `PRINT_END` ends with `SDCARD_RESET_FILE`, which
Klipper refuses from inside the print file ("cannot be run from the sdcard"), so every print
ended in an error.

**Fix.** `SDCARD_RESET_FILE` runs only outside a print file; at the file's end Klipper closes it
and reports the print as complete itself. `PRINT_END` runs once per print: a second call (the
vendor program after the slicer's, or by hand) only reports "already ran". `START_PRINT` clears
the flag. With the vendor program alone nothing changes.

To call it from the slicer: in OrcaSlicer's printer settings, Machine G-code → Machine end G-code,
replace `;PRINT_END` with `PRINT_END`. Files sliced before still end without it when the vendor
program isn't running.

**Bed.** `PRINT_END` and `CANCEL_PRINT` lowered the bed only 10 mm. Now they lower it 50 mm, still
capped at the bottom endstop (Z 300), which makes it easier to take the print out. Fix 32 lowers
it further, to at least Z 200.

### 16 Calibration: leveling homes Z, Z offset with T0

**Leveling, problem.** `G29`, the leveling that the touchscreen starts, homed only X and Y, and Z
only if X and Y weren't homed when the macro started. But the first tool change or filament load
after power-on marks Z as homed at an assumed height of 2-3 mm (`SET_KINEMATIC_POSITION` in
`_raise_z` / `z_rise`). If you leveled after that, `G29` skipped Z homing and stored the `default`
mesh in a wrong Z frame. Our first `default` mesh was 0.9 mm off, very likely for this reason.
Prints with adaptive meshing (the default) are unaffected: `START_PRINT` homes Z itself.

**Fix.** `G29` runs a full `G28` every time, as `START_PRINT` does. Leveling takes a little longer
if Z was already homed; the bed now heats during homing. After installing, level once and save:
the mean of a good `default` mesh is close to that of the adaptive meshes (about -0.8 to
-0.95 mm here). `BED_MESH_CALIBRATE` sent by hand still trusts the homed state, so run `G28`
before it.

**Z offset, problem.** The probe's `z_offset` belongs to T0: the tool Z offsets in
`saved_variables.cfg` are measured against it, and Z homing always picks up T0. `PROBE_CALIBRATE`
(the paper test) ran with whatever tool was on the carriage, so with T1–T3 mounted it stored
`z_offset` shifted by that tool's Z offset, and every print after it was off by that much.

**Fix.** The vendor's `PROBE_CALIBRATE` wrapper picks up T0 first when another tool or none is on
the carriage.

### 20 Klipper starts at boot without the vendor touchscreen program

Only needed if you stop and disable the vendor touchscreen program (`makerbase-client`), for
example to run another screen program such as HelixScreen. **Don't combine it with the vendor
program:** with both starting at boot, the printer can lose its head configuration (step 2
below).

HelixScreen's installer enables Klipper itself since 1.2.0-beta.1
([#2336](https://github.com/prestonbrown/helixscreen/pull/2336)). With it, this fix only adds the
wait for the CAN bus. If you installed HelixScreen with an older version, updating it doesn't
enable Klipper afterwards: install this fix, or run `sudo systemctl enable klipper` once.

**Problem.** The vendor ships `klipper.service` disabled. At boot the touchscreen program
starts Klipper (`systemctl restart klipper`) after four steps of its own. Disable the program
and the printer comes up without Klipper: Moonraker and the web interface run, but the printer
is "not ready" until you start Klipper by hand (`sudo systemctl start klipper`).

The four steps, from the program's log and the scripts in `~/TM_T1/scripts/` (System 1.1.13).
None is needed at a normal boot:

1. `merge_config.py`: adds keys that are missing from `saved_variables.cfg` and `tmt1.ini`
   from `~/TM_T1/factory_settings/`, keeping existing values. Only matters after a firmware
   update, which runs the vendor program anyway.
2. `canbus_query.py can0`: scans the CAN bus and matches the toolhead boards' UUIDs with
   `wm_zru_thr0-3.cfg`. If fewer heads answer than before, it copies a template
   (`~/TM_T1/other/printer<N>.cfg`) over `printer.cfg`: the "head configuration wiped after a
   CAN timeout" fault under [Findings](#findings-that-are-not-fixed-here). Only needed after
   swapping a toolhead board; skipping it is the safer side. The scan only sees boards that no
   running Klipper has claimed yet, so if Klipper starts at the same time, it can count too few
   heads and do exactly this. (Read from the script; not seen happening.)
3. `read_write_diameter.sh <n> 0`: only reads each tool's `nozzle_diameter` for the screen.
4. `set_zru_include.sh 1`: makes sure `[include zru-s.cfg]` (chamber heater, air filter) is
   active in `printer.cfg`. Nothing else turns it off.

**Fix.** Enable `klipper.service`, with an override that starts it after the network and waits
up to 30 s for `can0` (seven of the eight MCUs are on CAN; `ifupdown` brings it up from
`/etc/network/interfaces.d/can0`). Not part of `install.sh` and not a patch; install by hand:

```bash
scp system/klipper.service.d/zr-wait-can0.conf t13dp@<printer-ip>:/tmp/
ssh t13dp@<printer-ip> 'sudo install -D -m 644 /tmp/zr-wait-can0.conf /etc/systemd/system/klipper.service.d/zr-wait-can0.conf && sudo systemctl daemon-reload && sudo systemctl enable klipper'
```

Undo: `sudo systemctl disable klipper`, delete the override, `sudo systemctl daemon-reload`.
**Before you turn the vendor program back on** (for a firmware update, or for good), run
`sudo systemctl disable klipper`, because of step 2 above. Enable it again when you switch
back. With HelixScreen installed, use the commands under
[Switching to the vendor program and back](#switching-to-the-vendor-program-and-back). A firmware update or factory reset may
disable `klipper.service` again: check `systemctl is-enabled klipper` after one.

### 24 Z adjustment stays with its tool, safe "Save Z offset"

**Problem 1.** Every tool change sets the tool's stored offset again. If you adjusted Z during a
print (the Z buttons in Fluidd or on the screen), the adjustment was gone after the next change.

**Fix 1.** The adjustment is noted for the tool that is on the carriage and added again whenever
that tool comes back, also after a pause or a swap to a spare tool and back. The other tools keep
theirs. The notes are cleared at the next print start and at a Klipper restart, so save an
adjustment you want to keep. `_Z_LIVE` in the console shows the current values.

**Problem 2.** "Save Z offset" in Fluidd (`Z_OFFSET_APPLY_PROBE`) takes the whole current offset.
With T1-T3 on the carriage that includes the tool's own offset from the tool calibration (up to
0.11 mm here), which then shifted all four tools. HelixScreen sends only the adjustment, so its
save was not affected.

**Fix 2.** Only your adjustment is saved. It goes to the probe's `z_offset`, so it still applies to
all tools, and only after `SAVE_CONFIG` and the restart. If the tools have different adjustments,
saving is refused; `Z_OFFSET_APPLY_PROBE TOOL=<n>` uses the value of tool n.

**Problem 3.** Fluidd offers `Z_OFFSET_APPLY_ENDSTOP` in the same menu. Z homes at the bottom
endstop on this printer, so that would change the Z travel (`position_endstop`) instead.

**Fix 3.** That command is blocked with an explanation.

`z_adjust.cfg` wraps `SET_GCODE_OFFSET` and the two save commands, and replaces the vendor's
`_OFFSET_SET` with a copy that adds the noted value.

### 25 Guided extruder test

Shows whether the four extruders feed the same length, so that one flow value per filament fits
every tool. `EXTRUDER_CAL` asks for the tool (or `EXTRUDER_CAL T=1 TEMP=220`) and guides you with
prompts in Fluidd or HelixScreen:

1. Load the same filament into every tool first. A loose piece of at least 40 cm works too.
2. The printer picks up the tool, primes it, switches the heater off and comes to the front.
3. Pull the tube off the inlet, mark the filament 120 mm above it and press **Feed 100 mm**. The
   nozzle is still hot, so stay at the top of the tool.
4. The tool moves to the purge spot, heats, waits 20 s, feeds 100 mm in 100 s and comes back.
5. Measure from the inlet to the mark, set the value with the buttons and save it. 20.0 mm is
   perfect.

`EXTRUDER_CAL_REPORT` compares the tools and shows the `rotation_distance` that would fit. Nothing
is written to `printer.cfg`. How to read it:

- **Up to 0.5 mm difference** is the reading error of a ruler: the tools match. Measure each tool
  two or three times.
- **One tool off by about 1 mm or more, repeatable:** correct that tool's `rotation_distance`, so
  that it matches the others. Your filament profiles stay as they are, unless you tuned them on
  that tool.
- **All tools off by the same amount:** you decide whether to correct it, see below.

**All tools off by the same amount: correct it or leave it?** Correcting it doesn't improve prints
that already come out right: flow ratios tuned on this printer already contain the error.

| | Leave it | Correct it |
|---|---|---|
| Advantages | Nothing to do. Your filament profiles and sliced files stay valid. | 100 mm in the G-code are 100 mm of filament. Your flow ratios no longer contain the printer's error, so profiles are easier to copy from and to other printers. |
| Disadvantages | Profiles from other printers extrude too much or too little by this error until you tune them. | You have to adapt every filament profile tuned on this printer and slice old files again. A factory reset or firmware update can bring the old value back. |

To correct it:

1. Take the new value from `EXTRUDER_CAL_REPORT` ("exact would be"). It is the old
   `rotation_distance` × fed mm / 100. If the tools are within 0.5 mm of each other, use the average
   for all of them.
2. Enter it as `rotation_distance` in `printer.cfg`, in `[extruder]`, `[extruder1]`, `[extruder2]`
   and `[extruder3]`, and restart Klipper.
3. Change the flow ratio of every filament profile that you tuned on this printer: new flow
   ratio = old flow ratio × new `rotation_distance` / old `rotation_distance`. These filaments then
   extrude the same amount as before.
4. Leave the flow ratio of profiles that you never tuned on this printer, and run a flow test. They
   now extrude a different amount than before.
5. Pressure advance stays the same. Retractions change by the same few percent, which is normally
   too little to matter.
6. Slice old files again, because their G-code contains the old flow ratio. Saved projects can
   contain it too, so check the filament settings after opening one.

Example: all tools feed 104.2 mm. The new `rotation_distance` is 21.018 × 1.042 = 21.9, and a flow
ratio of 0.93 becomes 0.93 × 21.9 / 21.018 = 0.969.

The two changes belong together. If a factory reset or firmware update brings the old
`rotation_distance` back, enter yours again, otherwise the adapted profiles extrude the wrong amount.

It refuses to start during a print. The tool's filament sensor is off during the test, so that
touching the filament doesn't start the automatic load; **Finish** or `EXTRUDER_CAL_END` turns it
on again. `EXTRUDER_CAL_REPORT CLEAR=1` deletes the results (`ecal_t0`-`ecal_t3` in
`saved_variables.cfg`).

The idea comes from `WM_ESTEP_CAL` in
[ducati1198/WM_Ultra_Vanilla_Klipper](https://github.com/ducati1198/WM_Ultra_Vanilla_Klipper),
which also saves the value; the code here is our own.

### 26 Pushing filament in keeps the tool mounted

**Problem.** Pushing filament into a tool outside a print loads and purges it. The vendor's insert
handler then always parked the tool, even if it was on the carriage before.

**Fix.** The carriage is restored afterwards, as `LOAD_FILAMENT` does (fix 12):

- **The tool was mounted:** it stays mounted. It cools to 160 °C with the part fan and is wiped once
  more.
- **Another tool was mounted:** that one is picked up again.
- **No tool was mounted:** the loaded tool is parked, as before.

This also applies while a print is paused: the mounted tool stays on after reloading it.

### 27 Stricter tool offset calibration

**Problem.** The tool offsets (X, Y and Z of T1-T3 relative to T0) are measured by touching the bed
and the sensor post at the back right with each nozzle. With its factory firmware, our load cell
board sometimes reported a touch while the nozzle was still in the air: 30 of 77 touches in one
run. The vendor's calibration accepts touches that are up to 0.5 mm apart, so a false one can end up
in the result, and it saves each tool without asking. Parts printed with two tools then don't line
up. On our printer the saved offset of T3 was off by 0.23 mm in X and 0.13 mm in Y; we don't know
whether a false touch caused it.

**Fix.** `ZR_CALIBRATE_TOOL_OFFSETS` measures all tools with the same moves, but more strictly:

- Every nozzle is cleaned the same way: heated to 200 °C, filament pulled back 5 mm, wiped at 160
  and 120 °C. It is measured at 80 °C.
- The touches on one side of the post must agree within 0.05 mm. If they don't, that side is
  measured again, up to 30 times; after that, the calibration stops.
- The height is the median of 5 touches on the bed.
- Nothing is saved without asking.

How to use it:

1. Clear the bed and run `ZR_CALIBRATE_TOOL_OFFSETS` from the console or the macro list. Fluidd and
   HelixScreen show the prompts.
2. Press **Start**. It takes about 20 minutes.
3. A prompt shows the new offsets and, in brackets, the change from the saved ones. **Save** stores
   them for all tools, **Discard** keeps the old ones. To only check the offsets, press **Discard**.
4. After saving, watch the first layer of T1-T3 in the next print, because their heights may have
   changed too.

If the prompt is gone, `SAVE_MEASURED_TOOL_OFFSETS` saves the last measurement until the next one
or a Klipper restart. Values more than 2 mm (X, Y) or 1 mm (Z) from T0 can't be saved. After an
error the saved offsets stay as they were, and the nozzle heaters are switched off.

T0 is the reference. If all three tools show about the same change, T0 itself has moved.

The vendor's calibration macros are unchanged.

**Load cell firmware (optional).** The macro rejects false touches but doesn't prevent them.
[ducati1198/wm-load-cell-mcu](https://github.com/ducati1198/wm-load-cell-mcu) has a newer firmware
for the load cell board. With its V3 we still got 29 false touches of 274, all rejected by the macro.
Flashing is at your own risk and not part of this repository.

### 28 Purge beside the bed

**Problem.** HelixScreen's **Purge** button runs a macro named `PURGE` if there is one. The vendor's
configuration has none. The button then pushes out 50 mm of filament at up to 10 mm/s wherever the
head stands, which can be over the plate, and doesn't wipe the nozzle.

**Fix.** A `PURGE` macro for the tool on the carriage. HelixScreen finds it by its name; there is
nothing to set up. It also works from Fluidd or the console. It:

1. homes X and Y if needed and moves to X−13 Y80, on the same path as `LOAD_FILAMENT` (fix 12);
2. heats to `PURGE_TEMP`, which HelixScreen fills in (180–300 °C; other values are refused).
   Without it: the tool's current target if that is at least 180 °C, else 220 °C;
3. purges 50 mm at 4 mm/s (`variable_extrude_length` changes the length);
4. cools to 160 °C with the part fan, wipes the nozzle and turns the heater off.

It stops with an error while a print is running or with no tool mounted. While a print is paused it
is allowed, and `RESUME` heats the tool again; the paused case has not been tested on the printer
yet.

If you change the macro, keep `PURGE_TEMP` its only parameter. With another one, HelixScreen asks
for the values at every purge.

### 29 The active tool turns green again

**Problem.** While printing or paused, the LED watch of fix 11 left the active tool alone, so a
color set over its green stayed. Reloading the active tool during a pause (`LOAD_FILAMENT` or
pushing filament in) left it blue, and a Fluidd page sends old colors back once the LED's color
window was opened there.

**Fix.** While printing or paused, the active tool's LED is checked every 2 seconds and set green
again if it isn't. The work moved into its own macro, `_LED_REFRESH`: the `delayed_gcode` read the
printer state before it waited for a running macro, so after a filament insert it set blue over
the new green.

### 30 RESUME returns across, then straight down

**Problem.** The vendor's `RESUME` returned to the print position with all axes at once at
60 mm/s, so the nozzle came down diagonally over the print. After a tool swap during the pause
(fix 09) the return was diagonal too.

**Fix.** `RESUME` moves at the raised height to the print position at 150 mm/s, then straight
down at 15 mm/s. Both cases use the same move.

### 31 Z stepper current 1.0 A against ZRU-C013

From [switch87](https://github.com/switch87)'s fork.

**Problem.** With the Z motor at 1.2 A, a print can stop with
`ZRU-C013: Z-axis motor identification error`.

**Fix.** `[tmc2209 stepper_z] run_current: 1.0`, as WonderMaker's after-sales team advises against
this error. System 1.0.71 shipped with 1.0 A.

### 32 Bed down to Z 200 after a print

From [switch87](https://github.com/switch87)'s fork.

**Problem.** After a low print, the 50 mm drop of fix 14 leaves the bed high up, close under the
toolheads, and the print is hard to reach.

**Fix.** `PRINT_END` and `CANCEL_PRINT` lower the bed 50 mm and at least to Z 200, never past the
bottom endstop (Z 300). A tall print still goes 50 mm further down. The value is
`variable_end_z: 200` in `[gcode_macro PRINT_END]` in `macros.cfg`; for one session:
`SET_GCODE_VARIABLE MACRO=PRINT_END VARIABLE=end_z VALUE=250`.

### 33 Chamber light from Fluidd and OrcaSlicer

**Problem.** Fix 07 switches the case light only with commands. Fluidd shows buttons for macros,
not for commands, so there was no button for the light in Fluidd, nor in OrcaSlicer's **Device**
tab, which shows Fluidd for this printer.

**Fix.** Two parts:

- `moonraker.conf` gets a Moonraker power device `chamber_light` on `output_pin case_light`.
  Fluidd shows it in its power menu (the power icon at the top), with an on/off switch, also inside
  OrcaSlicer. Moonraker's power API switches it as well:
  `POST /machine/device_power/device` with `{"device": "chamber_light", "action": "toggle"}`.
- `case_light.cfg` gets the macro `WM_CHAMBER_LIGHT STATE=on|off|toggle` (`VALUE=1`/`0` also
  works). That is the name the [WM Device plugin for
  OrcaSlicer](https://github.com/ducati1198/wm-orca-slicer-plugin) looks for, so its Light button
  switches the light through Klipper. In Fluidd it is a macro button.

Moonraker reads `moonraker.conf` only when it starts, so the installer restarts Moonraker before
Klipper. The light can be switched during a print.

### 34 Print start with the first tool

> This changes what the printer does at the start of **every** print. Read
> [docs/print-start.md](docs/print-start.md) first: the full order, the reasons, all settings, what
> to check at the first print, and what has been tested.

**Problem.** `START_PRINT` homes and probes with T0, also when the print starts with another tool:
two extra tool changes. The bed heats with no tool near it. With a heated chamber, OrcaSlicer's
`M191` holds up everything until the chamber is warm. And if a tool isn't picked up, the vendor's
macro goes on and probes the bed without a nozzle.

**Fix.** `START_PRINT` now

1. homes and picks up the tool that prints first; if that fails, the print stops with an error;
2. brings the bed up to 2 mm below it, so the heat of the bed and the chamber warms the tool;
3. waits for the chamber, then for the bed. The bed starts heating only when the chamber is warm, so
   the two don't draw full power together. Without a chamber it heats from the start;
4. heats the nozzle to 140 °C beside the bed, wipes it and probes the bed with the same tool. The
   tool's saved Z offset is taken off, so the mesh is the one T0 would measure.

**Clear the bed before every print:** the bed now comes up close to the nozzle right after homing.

**Turn it off** with `variable_bed_heat_z: 0` in `[gcode_macro START_PRINT]` (`macros.cfg`), or until
the next restart with `SET_GCODE_VARIABLE MACRO=START_PRINT VARIABLE=bed_heat_z VALUE=0`. The old
start with T0 is then back completely.

## Findings that are not fixed here

From the same review. Known issues and how to live with them.

**Bed and probing**

- **Every print adds a `printer-<date>.cfg` file** (about 12 KB) to the config folder, because
  `START_PRINT` saves the adaptive mesh with `SAVE_CONFIG`. Harmless; the touchscreen's "Clear
  memory" deletes them.
- **`WIPE_NOZZLE_SIMPLE` (vendor) redefines Z = 0** with `SET_KINEMATIC_POSITION`. Nothing calls
  it; don't run it by hand.

**Tool changer**

- **Collision detection is off while printing.** The vendor module disables it at start-up;
  only the tool offset calibration enables it. The `[collision_detect]` values in
  `change_extruder.cfg` are never used.
- **Per-tool flow (`M221 S<percent> T<n>`) is reset to 100 % at every print end** and Klipper
  start (`RESET_FLOW_EXTRUDER`). To use a per-tool flow correction, put the `M221` lines in the
  slicer's machine start G-code **before** `START_PRINT`.
- **The tool change sets pressure advance 0.04** on the new tool. Harmless when the slicer sends
  `SET_PRESSURE_ADVANCE` after each `Tn` (OrcaSlicer does, from the filament profile).
- **This vendor Klipper's `RESTORE_GCODE_STATE` doesn't restore G-code offsets**; the tool
  change macros apply the tool offset afterwards themselves.
- **Dead vendor code:** `_SAVE_SPEED` / `_RESTORE_SPEED` have no callers and swap velocity and
  acceleration; don't call them. Five calibration macros exist twice (`offset_calibrate.cfg` and
  `change_macros.cfg`); the later ones in `change_macros.cfg` are active.

**Filament and sensors**

- **Hub sensors are tension sensors.** The four sensors in the hub (`path_0`-`path_3`, errors
  ZRU-M003/006/009/012 "filament tangled") open when the filament pulls hard. That pauses the
  print at once, which is right (the spring has only about 10 mm of travel). Repeated "tangled"
  pauses without a tangle point to drag on the input side: a spool turning stiffly on its
  holder, crossed windings, tight tube bends. A tangle alarm shortly before a spool's end is
  normal: its last turns are fixed to the core.
- **Error codes count tools from 1:** "Toolhead 3" is T2. `klippy.log` shows which sensor fired
  right after a `ZRU-M` message.
- **Touchscreen Load plus pushing filament in loads twice.** Pushing filament into an empty
  active tool starts the vendor's insert handler, which loads, purges, wipes and parks the
  tool. The Load button's own `EXTRUDE_FILAMENT` then finds no tool on the carriage and fails
  with ZRU-T016 (harmless). With fix 26 a mounted tool stays on, so the Load button purges a second
  time instead. Simpler: after Unload, just push the new filament in until the gears
  grab it. This works for the active tool, outside a print.
- **Load, unload and purge use 220 °C** (vendor). Fine for PLA and workable for PETG. For higher
  temperatures use fix 12 (`TEMP=`) or heat the tool first.

**Motion, cooling, chamber**

- **Acceleration and input shaping.** `max_accel` is 20,000 mm/s². With the printer's own input
  shaper results (here X `ei` 43 Hz, Y `mzv` 40 Hz), Klipper suggests at most about 3,400 (X)
  and 4,800 (Y) mm/s² for sharp corners. Keep the slicer's outer wall and top surface
  accelerations near those values where corners matter.
- **`START_PRINT` ignores its `CHAMBER` parameter.** For heated-chamber prints (ABS/ASA), use the
  slicer's chamber temperature control or add `M191 S<temp>` to the start G-code. `M191` also
  waits for a hot chamber to cool down to the target. With fix 34, an `M191` before `START_PRINT`
  only starts the heater; `START_PRINT` waits, and doesn't wait for cooling down.
- **The exhaust/filter fan (`M106 P3`) runs only if the slicer's "air filtration" is enabled**
  in the filament profile.

**Host and touchscreen program**

- **Moonraker trusts every private network address** (`trusted_clients` in `moonraker.conf`):
  any device on your LAN can start or cancel prints, send G-code, change config files and reboot
  the printer without a login. Narrow `trusted_clients` to your PCs plus `127.0.0.0/8` (the
  touchscreen program needs it) and use an API key elsewhere; the slicer's upload then needs the
  key.
- **The journal may use up to 500 MB** of the 7 GB root filesystem; see the journald-storage-limit
  mod in
  [clutchkick512/WonderMaker-ZR-Ultra-S-Mods](https://github.com/clutchkick512/WonderMaker-ZR-Ultra-S-Mods).
- **Faults in the vendor touchscreen program** (found by
  [Wondermaker+](https://github.com/anselor/Wondermaker_plus), which fixes them with binary
  patches): Wi-Fi reconnection gives up after some failures (open the Wi-Fi page on the
  touchscreen; Ethernet is no way out, `eth0` shows up in Linux but has no working hardware behind
  it on the printer checked); after a CAN timeout (e.g. a USB hub reset) the program may wipe
  the configuration of all heads but the first and set the head count to 1 (restore `wm_zru_*.cfg`,
  the SAVE_CONFIG block and `saved_variables.cfg` from a backup); power-loss recovery applies mesh
  and tool offsets twice (check the first layers after such a resume).

## Tool: remote touchscreen

[`tools/zr-remote-screen.py`](tools/zr-remote-screen.py) shows the printer's touchscreen in a
window on your PC and turns mouse clicks into touches. It's useful for testing screen changes, or
for using the touchscreen's functions from your desk. Needs Python 3 with tkinter (included in
the python.org installers); nothing to install on the printer.

```bash
python tools/zr-remote-screen.py <printer-ip> [--scale 2] [--fps 8]
```

- Left mouse button = touch (press, drag, release); mouse wheel = short swipe.
- `F12` saves a PNG screenshot in the current folder; `Esc` quits.
- It runs a small agent on the printer over SSH with `sudo` (only root may write to the touch
  device). The password comes from `ZR_SUDO_PASS` or is asked for. `--no-sudo` gives a view-only
  window.
- It reads the framebuffer (`/dev/fb0`), so it shows what the vendor program draws. A screen
  program that draws through DRM instead of fbdev leaves a stale frame there. One touch point
  only (no pinch).

HelixScreen draws through DRM, so this tool doesn't work with it. Use HelixScreen's own screen
sharing instead: turn it on under Settings > Connection > Screen Sharing, then open
`http://<printer-ip>/helixscreen/screen/` in a browser on your network.

## Tool: vendor messages in English

Many of the vendor's console messages, errors and macro descriptions are in Chinese.
[`tools/translate-messages.py`](tools/translate-messages.py) replaces them with English texts, in
four Klipper files (collision detection, tool offset calibration, MCU errors, `SAVE_CONFIG`) and
four config files (`macros.cfg`, `change_macros.cfg`, `offset_calibrate.cfg`, `test_macro.cfg`).
Comments and texts that only go to `klippy.log` stay Chinese. It works with or without the fixes
installed, before or after them.

```bash
scp tools/translate-messages.py t13dp@<printer-ip>:
ssh t13dp@<printer-ip> 'python3 translate-messages.py ~/klipper/klippy ~/printer_data/config'
ssh t13dp@<printer-ip> 'sudo systemctl restart klipper'
```

It prints what it changed and each text it didn't find. Running it again changes nothing. Klipper
has to be restarted as a service: `RESTART` doesn't reload Klipper's Python files. To put the
Chinese texts back, run it with `--undo` and restart Klipper again.

A firmware update or Restore Factory Settings brings the Chinese texts back; run it again
afterwards.

## Using HelixScreen instead of the vendor touchscreen program

[HelixScreen](https://github.com/prestonbrown/helixscreen) replaces the vendor touchscreen
program on our printer since 2026-12-12: faster, about 5 % of one core at idle against the
vendor program's 50-95 %.

**You need HelixScreen 1.2.0-beta.1 or newer** (as of 2026-12-19 a pre-release, on the Beta update
channel). It supports this printer
([prestonbrown/helixscreen#2311](https://github.com/prestonbrown/helixscreen/pull/2311)): detection,
bed mesh, Z offset, Load/Unload and mount/park for each tool, and the start-phase display. The
stable 1.1 versions run too, but take the ZR for another printer and offer no per-tool Load/Unload.
We run our own build of the same support.

HelixScreen has an
[install guide for the ZR Ultra-S](https://github.com/prestonbrown/helixscreen/blob/main/docs/user/guide/install-zr-ultra-s.md).

From this repository, a printer without the vendor program needs:
- **fix 14** plus `PRINT_END` in the slicer's end G-code (OrcaSlicer: Printer settings >
  Machine G-code > end G-code); the vendor program used to send it after each print;
- **fix 11**: the toolhead LEDs follow the filament switches;
- **fix 12**: Load/Unload for every tool, with the marker the ZR support looks for;
- **fix 28**: the Purge button purges beside the bed, not wherever the head stands;
- **fix 07**: the case light works without the vendor program;
- **fix 20**: Klipper starts at boot, after the CAN bus is up. If HelixScreen's installer didn't
  enable Klipper (see below), install it *before* the first reboot without the vendor program.

HelixScreen's installer (`install.sh` from its release) recognises `makerbase-client` and
disables it, and adds no Moonraker update entry here (the vendor's Moonraker is too old for
it). Since 1.2.0-beta.1 it also enables Klipper at boot and lists that in its plan; older versions
don't. Check with `systemctl is-enabled klipper`. Fix 20 does the same and also makes Klipper wait
for the CAN bus.

Lost without the vendor program:
- power-loss recovery (the vendor's version applies mesh and tool offsets twice anyway);
- the air filter fan switching on by itself during ABS prints: put `SET_FAN_SPEED FAN=air_fan
  SPEED=1` in the ABS filament profile's start G-code, or `M106 P3 S255` from the slicer;
- firmware and MCU updates: turn the vendor program back on for an update, see below.

### Switching to the vendor program and back

HelixScreen's installer adds a systemd override that keeps the vendor program from starting while
HelixScreen is installed. `systemctl enable --now makerbase-client` alone then starts nothing and
shows no error, so remove the override first. On the printer, with no print running:

```bash
sudo systemctl disable klipper
sudo systemctl disable --now helixscreen
sudo rm -f /etc/systemd/system/makerbase-client.service.d/helixscreen-competing.conf
sudo systemctl daemon-reload
sudo systemctl enable --now makerbase-client
```

Keep the first line: see step 2 under
[fix 20](#20-klipper-starts-at-boot-without-the-vendor-touchscreen-program). After the update,
switch back:

```bash
sudo systemctl disable --now makerbase-client
sudo systemctl enable klipper
sudo systemctl enable --now helixscreen
```

### HelixScreen plugin: Spare tools

A home tile and a page for `SET_SPARE_TOOL` (fix 09): choose on the touchscreen which tool takes
over when another one runs out of filament.

![Spare tools page: one row per tool with its material, filament state and the possible spares](helixscreen/screenshots/spare-tool-page.png)

- **Page:** one row per tool with its material, whether filament is loaded, and the tools that can
  be its spare, in their filament colors. Tap a tool to set it, **None** to clear it.
- **Same material only:** a tool with another material can't be chosen. If either material isn't
  set in HelixScreen, the choice is up to you. The macro itself doesn't check materials, so the
  page warns about a spare set by hand that has another material, and about one that is empty
  ([screenshot](helixscreen/screenshots/spare-tool-warning.png)).
- **Tile:** shows the spares that are set, for example 1 > 3
  ([screenshot](helixscreen/screenshots/spare-tool-tile.png)).

Colors and materials are the ones set for each tool in HelixScreen. Tool numbers follow its
"Number slots from 0" setting.

It needs fix 09 on the printer and HelixScreen 1.1.3 or newer.
To install it:

```bash
ssh t13dp@<printer-ip> 'mkdir -p ~/printer_data/config/helixscreen/plugins'
scp -r helixscreen/plugins/spare-tool t13dp@<printer-ip>:printer_data/config/helixscreen/plugins/
```

Then enable **Spare tools** in HelixScreen under Settings > Plugins, and add its tile to the home
screen from the widget catalog. It asks for two permissions: G-code, to send `SET_SPARE_TOOL`, and
Moonraker write access, which HelixScreen also requires for reading the filament colors and the
numbering setting. The plugin itself writes nothing there.

To remove it, disable it in Settings > Plugins and delete the `spare-tool` folder.

## Related projects

- [ducati1198/WM_Ultra_Vanilla_Klipper](https://github.com/ducati1198/WM_Ultra_Vanilla_Klipper):
  vanilla Klipper on a Raspberry Pi for the same printer. The ideas for the bed wait (fix 10) and
  the extruder test (fix 25) come from there.
- [anselor/Wondermaker_plus](https://github.com/anselor/Wondermaker_plus): a larger modification of
  the same printer (config, Klipper extras, patches of the touchscreen program). Found some of the
  same bugs independently.
- [clutchkick512/WonderMaker-ZR-Ultra-S-Mods](https://github.com/clutchkick512/WonderMaker-ZR-Ultra-S-Mods):
  smaller mods (journal size limit, timelapse cleanup, macro changes).

## License

[GPL-3.0](LICENSE), the license of Klipper, into which the module and the config run. The patches
and the files in `config/` are based on WonderMaker's configuration files.
