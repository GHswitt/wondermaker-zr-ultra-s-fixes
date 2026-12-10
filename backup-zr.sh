#!/usr/bin/env bash
# Back up the WonderMaker ZR Ultra S (TM-T1) to this PC, so its parts can be restored.
#
# Usage:  ./backup-zr.sh HOST [--full] [--gcodes] [--force] [--dest DIR]
#
#   HOST       the printer's IP address or host name (required), e.g. 192.168.1.50
#   (default)  info/                 versions, packages, partition table, checksums of vendor binaries
#              moonraker-db.bkp      Moonraker database (consistent copy via Moonraker's backup API)
#              home.tar.gz           /home/t13dp: printer_data (config, saved variables, database,
#                                    logs), TM_T1 (touchscreen program, factory_settings, power-loss
#                                    files), klipper (incl. the compiled vendor modules), moonraker,
#                                    klippy-env, moonraker-env, mcu_update (MCU firmware), fluidd,
#                                    crowsnest, timelapse. Without ~/.cache and print files.
#              system.tar.gz         /etc (services, nginx, Wi-Fi, journald), /root (serial number,
#                                    uuid, MAC, set_mac.sh, the vendor's boot.backup.img),
#                                    /usr/local (klipper_mcu), /usr/bin/usbdevice, crontabs
#   --full     also partitions/*.img.gz (raw: loader area with GPT and idbloader, uboot, trust,
#              misc, recovery, boot = kernel, eMMC boot0/boot1) and rootfs.tar.gz (whole root
#              filesystem). For disaster recovery; takes 10-20 min and about 2 GB.
#   --gcodes   include printer_data/gcodes (print files)
#   --force    run even while a print is running or paused (not recommended: the printer's
#              host does the compression, which costs CPU and disk I/O while Klipper prints)
#   --dest DIR parent folder for the backup (default: backups/ next to this script)
#
# Environment: ZR_USER (default t13dp, the printer's login),
#              ZR_SUDO_PASS (the vendor's factory password, default TM88888).
# Needs: ssh with key login, curl, tar, gzip, sha256sum (all in Git Bash).
# Restore: RESTORE.txt in each backup folder.

set -euo pipefail

HOST=
USER_=${ZR_USER:-t13dp}
PASS=${ZR_SUDO_PASS:-TM88888}
SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
DEST_PARENT="$SCRIPT_DIR/backups"
FULL=0 GCODES=0 FORCE=0

while [ $# -gt 0 ]; do
    case "$1" in
        --full) FULL=1 ;;
        --gcodes) GCODES=1 ;;
        --force) FORCE=1 ;;
        --dest) DEST_PARENT=$2; shift ;;
        -h|--help) sed -n '2,28p' "$0"; exit 0 ;;
        -*) echo "Unknown option: $1" >&2; exit 2 ;;
        *) [ -z "$HOST" ] || { echo "Only one HOST, got: $HOST and $1" >&2; exit 2; }
           HOST=$1 ;;
    esac
    shift
done
[ -n "$HOST" ] || { echo "Usage: $0 HOST [--full] [--gcodes] [--force] [--dest DIR]   (-h for help)" >&2; exit 2; }

SSH=(ssh -o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=15 "$USER_@$HOST")
QPASS=$(printf '%q' "$PASS")
# Remote prefix: run a command with sudo, password from the variable, low CPU and I/O priority.
SUDO="P=$QPASS; printf '%s\n' \"\$P\" | sudo -S -p '' nice -n 19 ionice -c3"

log() { printf '[%s] %s\n' "$(date +%H:%M:%S)" "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

# ---------------------------------------------------------------- preflight
log "Checking $USER_@$HOST"
"${SSH[@]}" true 2>/dev/null || die "ssh to $USER_@$HOST failed (key login needed)"
"${SSH[@]}" "$SUDO true" 2>/dev/null || die "sudo on the printer failed (check ZR_SUDO_PASS)"

state=$(curl -s --max-time 5 "http://$HOST/printer/objects/query?print_stats" \
        | grep -o '"state": *"[a-z]*"' | sed 's/.*"\([a-z]*\)"$/\1/' || true)
log "Print state: ${state:-unknown (Moonraker not reachable)}"
if [ "$state" = printing ] || [ "$state" = paused ]; then
    [ $FORCE = 1 ] || die "printer is $state; run again after the print, or use --force"
    log "WARNING: backing up during a print (--force)"
fi

STAMP=$(date +%Y%m%d-%H%M%S)
DEST="$DEST_PARENT/zr-$STAMP"
mkdir -p "$DEST/info"
log "Writing to $DEST"

# tar exit code 1 only means "a file changed while being read" (logs); treat >1 as failure.
TAR_OK='rc=$?; [ $rc -le 1 ] || exit $rc'

# ---------------------------------------------------------------- info
log "Collecting system information"
"${SSH[@]}" "bash -s" > "$DEST/info/system-info.txt" 2>&1 <<EOF || log "WARNING: some info commands failed"
S() { P=$QPASS; printf '%s\n' "\$P" | sudo -S -p '' "\$@"; }
sec() { printf '\n===== %s\n' "\$*"; }
sec date; date -Is
sec uname; uname -a
sec os-release; cat /etc/os-release
sec iso_version.txt; cat ~/iso_version.txt
sec mcu_update/mcu_info.ini; cat ~/mcu_update/mcu_info.ini
sec 'Moonraker printer/info'; curl -s localhost:7125/printer/info
sec 'MCU versions'; curl -s 'localhost:7125/printer/objects/query?mcu&mcu%20EX_T&mcu%20HUB&mcu%20CELL&mcu%20T0&mcu%20T1&mcu%20T2&mcu%20T3' | grep -o '"mcu_version": *"[^"]*"'
sec 'Moonraker server/info'; curl -s localhost:7125/server/info
sec lsblk; lsblk -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINT,PARTLABEL,UUID
sec 'partition table (sfdisk -d)'; S sfdisk -d /dev/mmcblk0
sec df; df -h
sec 'ip addr'; ip addr
sec 'enabled unit files'; systemctl list-unit-files --state=enabled --no-pager
sec 'running services'; systemctl list-units --type=service --state=running --no-pager
sec 'crontab t13dp'; crontab -l 2>&1
sec 'crontab root'; S crontab -l 2>&1
sec 'sha256 vendor binaries'; cd ~ && sha256sum TM_T1/bin/client klipper/klippy/extras/*.so klipper/klippy/chelper/*.so mcu_update/*.bin /usr/local/bin/klipper_mcu 2>&1
EOF
"${SSH[@]}" "dpkg -l" > "$DEST/info/dpkg-l.txt" 2>&1 || true
"${SSH[@]}" "~/klippy-env/bin/pip freeze" > "$DEST/info/pip-klippy-env.txt" 2>&1 || true
"${SSH[@]}" "~/moonraker-env/bin/pip freeze" > "$DEST/info/pip-moonraker-env.txt" 2>&1 || true

# ---------------------------------------------------------------- Moonraker database
log "Moonraker database"
if curl -s --max-time 20 -X POST "http://$HOST/server/database/backup?filename=zr-backup.bkp" \
        | grep -q backup_path; then
    "${SSH[@]}" "cat ~/printer_data/backup/database/zr-backup.bkp" > "$DEST/moonraker-db.bkp"
else
    log "WARNING: Moonraker database backup API failed; home.tar.gz still has printer_data/database"
fi

# ---------------------------------------------------------------- home
log "home.tar.gz (/home/t13dp)"
EXCL="--exclude=./.cache --exclude=./printer_data/comms"
[ $GCODES = 1 ] || EXCL="$EXCL --exclude=./printer_data/gcodes"
"${SSH[@]}" "$SUDO tar --numeric-owner $EXCL -C /home/t13dp -czf - . 2>/tmp/zr-backup-tar.log; $TAR_OK" \
    > "$DEST/home.tar.gz" || die "home.tar.gz failed (see /tmp/zr-backup-tar.log on the printer)"

# ---------------------------------------------------------------- system
log "system.tar.gz (/etc, /root, /usr/local, usbdevice, crontabs)"
"${SSH[@]}" "$SUDO tar --numeric-owner --exclude=./root/.cache -C / -czf - ./etc ./root ./usr/local ./usr/bin/usbdevice \$(test -d /var/spool/cron && echo ./var/spool/cron) 2>/tmp/zr-backup-tar.log; $TAR_OK" \
    > "$DEST/system.tar.gz" || die "system.tar.gz failed (see /tmp/zr-backup-tar.log on the printer)"

# ---------------------------------------------------------------- full
if [ $FULL = 1 ]; then
    mkdir -p "$DEST/partitions"
    log "Raw partitions"
    # Loader area: sectors 0-8191 (protective MBR, GPT, Rockchip idbloader at sector 64).
    "${SSH[@]}" "$SUDO dd if=/dev/mmcblk0 bs=512 count=8192 status=none | gzip -c" \
        > "$DEST/partitions/loader-area_sectors0-8191.img.gz"
    for p in mmcblk0p1:uboot mmcblk0p2:trust mmcblk0p3:misc mmcblk0p4:recovery mmcblk0p5:boot \
             mmcblk0boot0:emmc-boot0 mmcblk0boot1:emmc-boot1; do
        dev=${p%%:*} name=${p#*:}
        log "  $name ($dev)"
        "${SSH[@]}" "$SUDO dd if=/dev/$dev bs=1M status=none | gzip -c" \
            > "$DEST/partitions/$name.img.gz" || die "dd of $dev failed"
    done
    log "rootfs.tar.gz (whole root filesystem; this takes a while)"
    REXCL="--exclude='./tmp/*' --exclude=./home/t13dp/.cache --exclude=./root/.cache --exclude='./var/cache/apt/archives/*.deb' --exclude=./home/t13dp/printer_data/comms"
    [ $GCODES = 1 ] || REXCL="$REXCL --exclude='./home/t13dp/printer_data/gcodes/*'"
    "${SSH[@]}" "$SUDO tar --numeric-owner --one-file-system --xattrs --acls $REXCL -C / -czf - . 2>/tmp/zr-backup-tar.log; $TAR_OK" \
        > "$DEST/rootfs.tar.gz" || die "rootfs.tar.gz failed (see /tmp/zr-backup-tar.log on the printer)"
fi

# ---------------------------------------------------------------- verify
log "Verifying archives"
cd "$DEST"
for f in *.tar.gz partitions/*.img.gz; do
    [ -e "$f" ] || continue
    [ -s "$f" ] || die "$f is empty"
    gzip -t "$f" || die "$f is corrupt"
done
for f in *.tar.gz; do
    tar -tzf "$f" > "info/${f%.tar.gz}.list" || die "cannot list $f"
    printf '%-16s %7s entries\n' "$f" "$(wc -l < "info/${f%.tar.gz}.list")" >> info/archive-counts.txt
done
grep -qx './printer_data/config/printer.cfg' info/home.list || die "home.tar.gz lacks printer.cfg"
grep -qx './TM_T1/bin/client' info/home.list || die "home.tar.gz lacks TM_T1/bin/client"
find . -type f ! -name SHA256SUMS -print0 | sort -z | xargs -0 sha256sum > SHA256SUMS

# ---------------------------------------------------------------- restore notes
sed -e "s|@HOST@|$HOST|g" -e "s|@USER@|$USER_|g" > RESTORE.txt <<'EOF'
Restoring the ZR Ultra S from this backup (host @USER@@@HOST@, sudo = factory password).
Not tested end to end; restore single parts first. Stop the services that use a part before
overwriting it, and never while printing.

Look first:   tar -tzf home.tar.gz | less        sha256sum -c SHA256SUMS

1. One config file:
     tar -xzf home.tar.gz ./printer_data/config/printer.cfg
     scp printer_data/config/printer.cfg @USER@@@HOST@:printer_data/config/
     then RESTART from Fluidd.

2. A whole folder under /home/t13dp (printer_data/config, TM_T1, klipper, moonraker, klippy-env,
   moonraker-env, mcu_update, ...), e.g. after "Restore Factory Settings" or a firmware update:
     scp home.tar.gz @USER@@@HOST@:/tmp/
     ssh @USER@@@HOST@
       sudo systemctl stop makerbase-client klipper moonraker
       sudo tar --numeric-owner -xzf /tmp/home.tar.gz -C /home/t13dp ./printer_data/config ./TM_T1
       sudo systemctl start moonraker klipper makerbase-client
   The CAN UUIDs are in printer_data/config/wm_zru_*.cfg, tool offsets and positions in
   saved_variables.cfg, calibration in the SAVE_CONFIG block of printer.cfg.

3. Moonraker database (history, Fluidd settings):
     scp moonraker-db.bkp @USER@@@HOST@:printer_data/backup/database/
     curl -X POST "http://@HOST@/server/database/restore?filename=moonraker-db.bkp"

4. System files (services, Wi-Fi, nginx, journald, /root identity files):
     scp system.tar.gz @USER@@@HOST@:/tmp/
     ssh @USER@@@HOST@ "sudo tar --numeric-owner -xzf /tmp/system.tar.gz -C / ./etc/systemd/system/makerbase-client.service"
   /root/serial_number, /root/uuid and /root/.mac_addr identify this printer.

5. MCU firmware: the images are in home.tar.gz under ./mcu_update/ (with mcu_update*.sh and
   mcu_info.ini). The vendor scripts flash them; nothing can be read back from the boards.

6. Disaster (OS will not boot, eMMC replaced) - only with a --full backup:
   partitions/*.img.gz are raw images of every partition before rootfs (loader area with GPT,
   uboot, trust, misc, recovery, boot = kernel) and the eMMC boot areas; rootfs.tar.gz is the root
   filesystem. Writing them back needs the Rockchip tools (maskrom mode, e.g. rkdeveloptool, or the
   vendor's USB boot.img update) and a fresh ext4 rootfs partition to unpack rootfs.tar.gz into
   (tar --numeric-owner --xattrs --acls -xzpf). This path is untested.
EOF

log "Done: $DEST"
du -sh "$DEST"/* | sed 's/^/    /'
