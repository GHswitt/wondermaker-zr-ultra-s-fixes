# Case light of the WonderMaker ZR Ultra S: CASE_LIGHT_ON / _OFF / _TOGGLE
#
# zr-fixes module (not from the vendor). The light hangs on GPIO76 of the host
# board, which the touchscreen client (~/TM_T1/bin/client, root) exports via
# sysfs. Output high = light on. Klipper runs as t13dp, so the udev rule
# /etc/udev/rules.d/99-zr-case-light.rules hands the GPIO's direction and
# value files to t13dp. The touchscreen does not learn about changes made here.
#
# Config:
#   [zr_case_light]
#   #gpio_path: /sys/class/gpio/gpio76
#
# The light also appears as "output_pin case_light" (status "value", command
# SET_PIN PIN=case_light VALUE=0..1, any value above 0 = on), so screen
# programs that handle Klipper output pins (HelixScreen) show and switch it
# like a chamber light. It is not a real [output_pin]: there is no config
# section of that name, and the GPIO is not on a Klipper MCU.
#
# Part of wondermaker-zr-ultra-s-fixes; install.sh installs it. A Klipper or firmware
# update may remove it: run install.sh again.


class ZrCaseLight:
    def __init__(self, config):
        self.printer = config.get_printer()
        self.gpio = config.get('gpio_path', '/sys/class/gpio/gpio76')
        gcode = self.printer.lookup_object('gcode')
        gcode.register_command('CASE_LIGHT_ON', self.cmd_ON,
                               desc="Switch the case light on")
        gcode.register_command('CASE_LIGHT_OFF', self.cmd_OFF,
                               desc="Switch the case light off")
        gcode.register_command('CASE_LIGHT_TOGGLE', self.cmd_TOGGLE,
                               desc="Toggle the case light")
        # Output-pin face for screen programs (see header).
        self.printer.add_object('output_pin case_light', self)
        gcode.register_mux_command('SET_PIN', 'PIN', 'case_light',
                                   self.cmd_SET_PIN,
                                   desc="Switch the case light (VALUE > 0 = on)")

    def _read(self):
        with open(self.gpio + '/direction') as f:
            direction = f.read().strip()
        if direction != 'out':
            return 0
        with open(self.gpio + '/value') as f:
            return int(f.read().strip())

    def _set(self, gcmd, on):
        # Writing high/low to direction sets output mode and level at once.
        try:
            with open(self.gpio + '/direction', 'w') as f:
                f.write('high' if on else 'low')
        except OSError as e:
            raise gcmd.error("Case light: cannot write %s/direction (%s)"
                             % (self.gpio, e))
        gcmd.respond_info("Case light %s" % ('on' if on else 'off'))

    def cmd_ON(self, gcmd):
        self._set(gcmd, True)

    def cmd_OFF(self, gcmd):
        self._set(gcmd, False)

    def cmd_TOGGLE(self, gcmd):
        try:
            current = self._read()
        except (OSError, ValueError) as e:
            raise gcmd.error("Case light: cannot read %s (%s)"
                             % (self.gpio, e))
        self._set(gcmd, not current)

    def cmd_SET_PIN(self, gcmd):
        value = gcmd.get_float('VALUE', minval=0., maxval=1.)
        self._set(gcmd, value > 0.)

    def get_status(self, eventtime):
        try:
            value = float(self._read())
        except (OSError, ValueError):
            value = None
        return {'value': value}


def load_config(config):
    return ZrCaseLight(config)
