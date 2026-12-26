#!/usr/bin/env bash
# Install or remove all fixes of this repo on a WonderMaker ZR Ultra-S, from a PC over SSH.
#
# Usage:  ./install.sh HOST [--remove] [--yes] [--no-restart]
#
#   HOST          the printer's IP address or host name (required), e.g. 192.168.1.50
#   (default)     install: apply every patch in patches/ to the printer's config, add the
#                 case light module and udev rule, patch Klipper's filament sensor module,
#                 restart Moonraker (only if moonraker.conf changed) and Klipper
#   --remove      remove: reverse every patch, delete the added files, restart as above
#   --yes         don't ask before writing to the printer
#   --no-restart  don't restart Moonraker and Klipper (the changes take effect at the next
#                 restart)
#
# All or nothing: the printer's config files are downloaded and the patches are applied to
# the local copies first. Only if every patch applies cleanly is anything written to the
# printer. For single fixes, apply the patch files by hand (see README.md).
# Refuses while a print is running or paused. Make a backup first (backup-zr.sh).
# The replaced files are also kept on the printer in ~/zr-fixes-backup/<timestamp>/ and on
# this PC in work/<timestamp>-<install|remove>/.
# Fixes from another version of this repo are neither removed nor overwritten: remove them
# with the version that installed them (the script shows the commands).
#
# Environment: ZR_USER (default t13dp, the printer's login),
#              ZR_SUDO_PASS (the vendor's factory password, default TM88888).
# Needs: bash, ssh with key login, curl, patch, cmp (all in Git Bash on Windows).

set -euo pipefail

HOST= REMOVE=0 YES=0 RESTART=1
USER_=${ZR_USER:-t13dp}
PASS=${ZR_SUDO_PASS:-TM88888}
DIR=$(cd "$(dirname "$0")" && pwd)
CFG=printer_data/config                       # relative to the printer user's home
VENDOR_FILES=(printer.cfg macros.cfg change_macros.cfg change_extruder.cfg moonraker.conf)
NEW_FILES=(case_light.cfg tool_swap.cfg led_status.cfg z_adjust.cfg extruder_cal.cfg tool_offsets.cfg)
VERSION=4                                     # raise it when a published patch changes
VERSION_FILE=zr-fixes-version.txt             # in the config folder: the installed version
MODULE=klipper/klippy/extras/zr_case_light.py
RULE=/etc/udev/rules.d/99-zr-case-light.rules
SENSOR=filament_switch_sensor.py              # vendor module, changed by fix 09
SENSOR_DIR=klipper/klippy/extras
TESTED_SYSTEM=System_1.1.13

usage() { echo "Usage: $0 HOST [--remove] [--yes] [--no-restart]   (-h for help)" >&2; exit 2; }
while [ $# -gt 0 ]; do
    case "$1" in
        --remove) REMOVE=1 ;;
        --yes) YES=1 ;;
        --no-restart) RESTART=0 ;;
        -h|--help) sed -n '2,25p' "$0"; exit 0 ;;
        -*) echo "Unknown option: $1" >&2; usage ;;
        *) [ -z "$HOST" ] || usage; HOST=$1 ;;
    esac
    shift
done
[ -n "$HOST" ] || usage

SSH=(ssh -o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=15 "$USER_@$HOST")
QPASS=$(printf '%q' "$PASS")
SUDO="P=$QPASS; printf '%s\n' \"\$P\" | sudo -S -p ''"   # remote prefix: sudo with the password

log() { printf '[%s] %s\n' "$(date +%H:%M:%S)" "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
moonraker() { curl -s --max-time 5 "http://$HOST/$1" || true; }
json_str() { { grep -o "\"$1\": *\"[^\"]*\"" || true; } | head -n 1 | sed 's/^[^:]*: *"//; s/"$//'; }

for tool in ssh curl patch cmp; do
    command -v $tool > /dev/null || die "$tool not found on this PC"
done
PATCHES=(); for p in "$DIR"/patches/*.patch; do [ ! -e "$p" ] || PATCHES+=("$p"); done
[ ${#PATCHES[@]} -gt 0 ] || die "no patches in $DIR/patches"
SENSOR_PATCH=$DIR/klipper/patches/09-runout-message.patch
[ -e "$SENSOR_PATCH" ] || die "$SENSOR_PATCH is missing"

# ---------------------------------------------------------------- preflight
log "Checking $USER_@$HOST"
"${SSH[@]}" true 2>/dev/null || die "ssh to $USER_@$HOST failed (key login needed, see README.md)"
"${SSH[@]}" "$SUDO true" 2>/dev/null || die "sudo on the printer failed (check ZR_SUDO_PASS)"

state=$(moonraker "printer/objects/query?print_stats" | json_str state)
log "Print state: ${state:-unknown (Moonraker not reachable)}"
case "$state" in
    printing|paused) die "printer is $state; run again after the print" ;;
esac

system=$("${SSH[@]}" "grep -o 'System_[0-9.]*' ~/iso_version.txt | tail -n 1" 2>/dev/null || true)
log "Firmware: ${system:-unknown}"
if [ "$system" != "$TESTED_SYSTEM" ]; then
    log "WARNING: the patches were made for $TESTED_SYSTEM. They are checked below; if one"
    log "         doesn't apply, nothing is changed on the printer."
fi

# Before version 2 the installer wrote no version file. Its patches differ from today's, so
# they can be reversed only with that version.
installed=$("${SSH[@]}" "cd ~/$CFG && if grep -q 'zr-fixes' ${VENDOR_FILES[*]}; then cat $VERSION_FILE 2>/dev/null || echo old; fi" 2>/dev/null) \
    || die "cannot read ~/$CFG on the printer"
if [ -n "$installed" ] && [ "$installed" != $VERSION ]; then
    [ "$installed" = old ] && tag=v1 || tag=v$installed
    cat >&2 <<EOF

The printer has the fixes of another version of this repo ($tag, or single patches applied by
hand). This version ($VERSION) can't remove or replace them. Nothing was changed.

Remove them with the version that installed them, then install this one:

    git checkout $tag
    bash install.sh $HOST --remove
    git checkout main
    ./install.sh $HOST

Without git: download that version from
https://github.com/GHswitt/wondermaker-zr-ultra-s-fixes/tree/$tag
Patches applied by hand: take each out with the file you applied, patch -p1 -R < FILE.

EOF
    die "other version installed"
fi

STAMP=$(date +%Y%m%d-%H%M%S)
if [ $REMOVE = 1 ]; then
    WORK=$DIR/work/$STAMP-remove
    FILES=("${VENDOR_FILES[@]}" "${NEW_FILES[@]}")
else
    WORK=$DIR/work/$STAMP-install
    FILES=("${VENDOR_FILES[@]}")
fi
mkdir -p "$WORK/orig/extras" "$WORK/new"

# ---------------------------------------------------------------- download and patch locally
log "Downloading ${FILES[*]}"
for f in "${FILES[@]}"; do
    if ! "${SSH[@]}" "cat ~/$CFG/$f" > "$WORK/orig/$f" 2>/dev/null; then
        if [ $REMOVE = 1 ] && ! grep -q 'zr-fixes' "$WORK/orig/printer.cfg"; then
            die "the fixes are not installed (no zr-fixes marker in printer.cfg)"
        fi
        # A file added to this version after the installation isn't there to remove.
        if [ $REMOVE = 1 ] && [[ " ${NEW_FILES[*]} " = *" $f "* ]] \
                && "${SSH[@]}" "[ ! -e ~/$CFG/$f ]" 2>/dev/null; then
            rm -f "$WORK/orig/$f"
            continue
        fi
        die "cannot read ~/$CFG/$f on the printer"
    fi
done
"${SSH[@]}" "cat ~/$SENSOR_DIR/$SENSOR" > "$WORK/orig/extras/$SENSOR" 2>/dev/null \
    || die "cannot read ~/$SENSOR_DIR/$SENSOR on the printer"

if [ $REMOVE = 1 ]; then
    grep -q 'zr-fixes' "$WORK/orig/printer.cfg" \
        || die "the fixes are not installed (no zr-fixes marker in printer.cfg)"
else
    found=$(cd "$WORK/orig" && grep -l 'zr-fixes' "${VENDOR_FILES[@]}" || true)
    [ -z "$found" ] || die "the fixes are already installed (zr-fixes markers in: $(echo $found)). To reinstall, run with --remove first."
fi

cp -pR "$WORK"/orig/* "$WORK/new/"
if [ $REMOVE = 1 ]; then
    ORDER=(); for ((i=${#PATCHES[@]}-1; i>=0; i--)); do ORDER+=("${PATCHES[i]}"); done
    PFLAG=-R
    log "Reversing ${#ORDER[@]} patches on local copies"
else
    ORDER=("${PATCHES[@]}")
    PFLAG=-N
    log "Applying ${#ORDER[@]} patches to local copies"
fi
# True if patch file $1 fits the local copies in the given direction (-N or -R).
fits() { patch -d "$WORK/new" -p1 -s -f --dry-run --no-backup-if-mismatch -r - "$2" < "$1" > /dev/null 2>&1; }
for p in "${ORDER[@]}"; do
    # A patch added to this version after the installation isn't there to reverse.
    if [ $REMOVE = 1 ] && ! fits "$p" -R && fits "$p" -N; then
        log "  --  $(basename "$p") is not installed, skipped"
        continue
    fi
    if ! patch -d "$WORK/new" -p1 -N -s --no-backup-if-mismatch -r - $PFLAG \
            < "$p" > "$WORK/patch.log" 2>&1; then
        cat "$WORK/patch.log" >&2
        die "$(basename "$p") does not apply to the printer's files. Nothing was changed on the printer. The files are in $WORK/orig."
    fi
    log "  ok  $(basename "$p")"
done
# The module is outside the config folder, so a factory reset leaves it patched, and a
# firmware update may bring the vendor's back: patch or reverse it only where needed.
if grep -q 'zr-fixes' "$WORK/orig/extras/$SENSOR"; then SENSOR_PATCHED=1; else SENSOR_PATCHED=0; fi
if [ $SENSOR_PATCHED = $REMOVE ]; then
    if ! patch -d "$WORK/new/extras" -p1 -N -s --no-backup-if-mismatch -r - \
            $([ $REMOVE = 0 ] || echo -R) < "$SENSOR_PATCH" > "$WORK/patch.log" 2>&1; then
        cat "$WORK/patch.log" >&2
        die "$(basename "$SENSOR_PATCH") does not apply to the printer's $SENSOR. Nothing was changed on the printer. The files are in $WORK/orig."
    fi
    log "  ok  $(basename "$SENSOR_PATCH")"
fi
if [ $REMOVE = 1 ]; then
    for f in "${NEW_FILES[@]}"; do
        if [ -s "$WORK/new/$f" ]; then
            die "$f was changed after installation and can't be removed cleanly. Nothing was changed on the printer."
        fi
        rm -f "$WORK/new/$f"
    done
fi

# ---------------------------------------------------------------- summary and confirmation
echo
echo "Changes for $HOST (full diff: $WORK/changes.diff):"
(cd "$WORK" && diff -ruN orig new > changes.diff) || true
for f in "${VENDOR_FILES[@]}" "${NEW_FILES[@]}"; do
    if [ -e "$WORK/new/$f" ] && [ ! -e "$WORK/orig/$f" ]; then echo "  new      $f"
    elif [ ! -e "$WORK/new/$f" ] && [ -e "$WORK/orig/$f" ]; then echo "  delete   $f"
    elif [ -e "$WORK/new/$f" ] && ! cmp -s "$WORK/orig/$f" "$WORK/new/$f"; then echo "  change   $f"
    fi
done
cmp -s "$WORK/orig/extras/$SENSOR" "$WORK/new/extras/$SENSOR" || echo "  change   ~/$SENSOR_DIR/$SENSOR"
if [ $REMOVE = 1 ]; then
    echo "  delete   ~/$MODULE, $RULE"
else
    echo "  new      ~/$MODULE, $RULE"
fi
if cmp -s "$WORK/orig/moonraker.conf" "$WORK/new/moonraker.conf"; then MOONRAKER=0; else MOONRAKER=1; fi
if [ $RESTART = 0 ]; then echo "  no restart (--no-restart)"
elif [ $MOONRAKER = 1 ]; then echo "  then restart Moonraker and Klipper"
else echo "  then restart Klipper"; fi
echo
if [ $YES = 0 ]; then
    read -r -p "Write these changes to the printer? [y/N] " answer
    case "$answer" in y|Y|yes|YES) ;; *) die "aborted; nothing was changed on the printer" ;; esac
fi

# ---------------------------------------------------------------- write to the printer
RB=zr-fixes-backup/$STAMP
log "Keeping the current files in ~/$RB on the printer"
"${SSH[@]}" "mkdir -p ~/$RB && cd ~/$CFG && for f in ${VENDOR_FILES[*]} ${NEW_FILES[*]}; do [ ! -e \$f ] || cp -p \$f ~/$RB/; done && cp -p ~/$SENSOR_DIR/$SENSOR ~/$RB/" \
    || die "cannot create ~/$RB on the printer; nothing was changed"

log "Writing config files"
for f in "${VENDOR_FILES[@]}" "${NEW_FILES[@]}"; do
    if [ -e "$WORK/new/$f" ]; then
        if [ ! -e "$WORK/orig/$f" ] || ! cmp -s "$WORK/orig/$f" "$WORK/new/$f"; then
            "${SSH[@]}" "cat > ~/$CFG/$f.zr-tmp && mv ~/$CFG/$f.zr-tmp ~/$CFG/$f" < "$WORK/new/$f" \
                || die "writing $f failed; restore the files from ~/$RB on the printer"
            log "  wrote    $f"
        fi
    elif [ -e "$WORK/orig/$f" ]; then
        "${SSH[@]}" "rm -f ~/$CFG/$f" || die "deleting $f failed"
        log "  deleted  $f"
    fi
done

if [ $REMOVE = 1 ]; then
    "${SSH[@]}" "rm -f ~/$CFG/$VERSION_FILE" || log "WARNING: deleting $VERSION_FILE failed"
else
    "${SSH[@]}" "echo $VERSION > ~/$CFG/$VERSION_FILE" || die "writing $VERSION_FILE failed"
fi

if ! cmp -s "$WORK/orig/extras/$SENSOR" "$WORK/new/extras/$SENSOR"; then
    "${SSH[@]}" "cat > ~/$SENSOR_DIR/$SENSOR.zr-tmp && mv ~/$SENSOR_DIR/$SENSOR.zr-tmp ~/$SENSOR_DIR/$SENSOR" \
        < "$WORK/new/extras/$SENSOR" || die "writing $SENSOR failed; restore the files from ~/$RB on the printer"
    log "  wrote    ~/$SENSOR_DIR/$SENSOR"
fi

if [ $REMOVE = 1 ]; then
    log "Removing the case light module and udev rule"
    "${SSH[@]}" "rm -f ~/$MODULE ~/klipper/klippy/extras/__pycache__/zr_case_light.*; $SUDO rm -f $RULE; $SUDO udevadm control --reload-rules" \
        || log "WARNING: removing the module or the udev rule failed"
else
    log "Installing the case light module and udev rule"
    "${SSH[@]}" "cat > ~/$MODULE" < "$DIR/klipper/extras/zr_case_light.py" \
        || die "writing ~/$MODULE failed"
    "${SSH[@]}" "cat > /tmp/99-zr-case-light.rules" < "$DIR/system/99-zr-case-light.rules" \
        || die "uploading the udev rule failed"
    # The rule exports GPIO76 and hands it to the user at boot; for this boot do both now.
    "${SSH[@]}" "$SUDO install -m 644 /tmp/99-zr-case-light.rules $RULE && rm -f /tmp/99-zr-case-light.rules \
        && { $SUDO udevadm control --reload-rules; } \
        && { [ -d /sys/class/gpio/gpio76 ] || { $SUDO sh -c 'echo 76 > /sys/class/gpio/export'; }; } \
        && { $SUDO chown $USER_ /sys/class/gpio/gpio76/direction /sys/class/gpio/gpio76/value; }" \
        || die "installing the udev rule failed"
fi

# ---------------------------------------------------------------- restart
# Moonraker reads moonraker.conf (fix 33) only at its start. Restart it first, so it is back
# and waiting when Klipper starts, as at boot.
if [ $RESTART = 1 ] && [ $MOONRAKER = 1 ]; then
    log "Restarting Moonraker"
    "${SSH[@]}" "$SUDO systemctl restart moonraker" || die "restarting Moonraker failed"
    for _ in $(seq 1 30); do
        sleep 2
        moonraker "server/info" | grep -q '"result"' && break
    done
    moonraker "server/info" | grep -q '"result"' \
        || die "Moonraker does not answer after 60 s. Undo: ./install.sh $HOST --remove, or copy the files from ~/$RB back"
    log "Moonraker is back"
fi
if [ $RESTART = 1 ]; then
    log "Restarting Klipper"
    "${SSH[@]}" "$SUDO systemctl restart klipper" || die "restarting Klipper failed"
    sleep 5
    for _ in $(seq 1 40); do
        info=$(moonraker "printer/info")
        kstate=$(printf '%s' "$info" | json_str state)
        case "$kstate" in
            ready) log "Klipper is ready"; break ;;
            error|shutdown)
                printf '%s\n' "$info" | json_str state_message | sed 's/\\n/\n/g' >&2
                die "Klipper reports $kstate. Undo: ./install.sh $HOST --remove, or copy the files from ~/$RB back" ;;
        esac
        sleep 2
    done
    [ "$kstate" = ready ] || log "WARNING: Klipper is not ready after 85 s (state: ${kstate:-unknown}); check Fluidd"
fi

log "Done. Previous files: ~/$RB on the printer, $WORK/orig here."
