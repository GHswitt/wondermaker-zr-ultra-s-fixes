#!/usr/bin/env python3
"""Remote view and control of the ZR Ultra S touchscreen.

Shows the printer's framebuffer (/dev/fb0) in a window and sends mouse input to the
panel's touch device (/dev/input/event0) as touch events, so the screen program
(HelixScreen or the vendor client) sees them as real touches.

    python zr-remote-screen.py HOST [--scale 1] [--fps 8] [--no-sudo]

HOST is the printer's IP address or host name, optionally with a user (default user:
t13dp, the printer's login). SSH key login must work (ssh t13dp@HOST without a password).

Mouse: left button = touch (press, drag, release). Wheel = short vertical swipe.
Keys: Esc quits, F12 saves a PNG screenshot in the current folder.

How it works: one SSH connection runs a small Python agent on the printer (Python 3.9,
no extra packages) under sudo, because only root may write to the touch device. The
agent sends a zlib-compressed frame only when the screen changed, and writes Linux
input_event records (multi-touch slot 0 plus BTN_TOUCH/ABS_X/ABS_Y) into event0.
The sudo password comes from the environment variable ZR_SUDO_PASS, else it is asked
for (the vendor's factory password is TM88888). --no-sudo runs the agent as the SSH
user (view only, unless that user is in the 'input' group).

Limits: the framebuffer shows what a screen program draws through fbdev (the vendor
client, HelixScreen with HELIX_DISPLAY_BACKEND=fbdev). With HelixScreen's DRM backend
/dev/fb0 holds a stale frame. Only one touch point (no pinch).
"""

import argparse
import base64
import getpass
import json
import os
import queue
import struct
import subprocess
import sys
import threading
import time
import tkinter as tk
import zlib

# ---------------------------------------------------------------- printer side
AGENT = r'''
import os, sys, struct, zlib, json, fcntl

def rd(path, default=None):
    try:
        with open(path) as f:
            return f.read().strip()
    except OSError:
        return default

base = "/sys/class/graphics/fb0/"
w, h = map(int, rd(base + "virtual_size").split(","))
bpp = int(rd(base + "bits_per_pixel"))
stride = int(rd(base + "stride", str(w * bpp // 8)))
info = {"w": w, "h": h, "bpp": bpp, "stride": stride, "touch": False}

evfd = None
try:
    evfd = os.open("/dev/input/event0", os.O_RDWR)
    def absrange(code):
        buf = bytearray(24)
        fcntl.ioctl(evfd, (2 << 30) | (24 << 16) | (ord("E") << 8) | (0x40 + code), buf)
        v = struct.unpack("6i", buf)
        return [v[1], v[2]]
    info.update(touch=True, xr=absrange(0x35), yr=absrange(0x36))
except OSError as e:
    info["touch_error"] = str(e)

out = sys.stdout.buffer
def send(tag, payload=b""):
    out.write(tag + struct.pack("<I", len(payload)) + payload)
    out.flush()

def ev(t, c, v):
    return struct.pack("qqHHi", 0, 0, t, c, v)   # struct input_event on aarch64

EV_SYN, EV_KEY, EV_ABS = 0, 1, 3
BTN_TOUCH, ABS_X, ABS_Y = 0x14A, 0x00, 0x01
MT_SLOT, MT_X, MT_Y, MT_ID = 0x2F, 0x35, 0x36, 0x39
track = 0

def touch(kind, x, y):
    global track
    e = [ev(EV_ABS, MT_SLOT, 0)]
    if kind == b"D":
        track = (track + 1) % 65535
        e += [ev(EV_ABS, MT_ID, track), ev(EV_ABS, MT_X, x), ev(EV_ABS, MT_Y, y),
              ev(EV_KEY, BTN_TOUCH, 1), ev(EV_ABS, ABS_X, x), ev(EV_ABS, ABS_Y, y)]
    elif kind == b"M":
        e += [ev(EV_ABS, MT_X, x), ev(EV_ABS, MT_Y, y), ev(EV_ABS, ABS_X, x), ev(EV_ABS, ABS_Y, y)]
    else:
        e += [ev(EV_ABS, MT_ID, -1), ev(EV_KEY, BTN_TOUCH, 0)]
    e.append(ev(EV_SYN, 0, 0))
    os.write(evfd, b"".join(e))

send(b"INFO", json.dumps(info).encode())
fb = os.open("/dev/fb0", os.O_RDONLY)
last = None
for line in sys.stdin.buffer:
    p = line.split()
    if not p:
        continue
    cmd = p[0]
    if cmd == b"F":
        data = os.pread(fb, stride * h, 0)
        if data == last:
            send(b"SAME")
        else:
            last = data
            send(b"FRAM", zlib.compress(data, 1))
    elif cmd in (b"D", b"M", b"U") and evfd is not None:
        x = int(p[1]) if len(p) > 1 else 0
        y = int(p[2]) if len(p) > 2 else 0
        touch(cmd, x, y)
    elif cmd == b"Q":
        break
'''


def remote_command(use_sudo):
    code = base64.b64encode(zlib.compress(AGENT.encode())).decode()
    boot = f"import base64,zlib;exec(zlib.decompress(base64.b64decode('{code}')))"
    py = f'python3 -u -c "{boot}"'
    return f"sudo -S -p '' {py}" if use_sudo else py


# ---------------------------------------------------------------- PC side
def png_bytes(w, h, rgb):
    rows = b"".join(b"\x00" + bytes(rgb[y * w * 3:(y + 1) * w * 3]) for y in range(h))
    def chunk(t, b):
        return struct.pack(">I", len(b)) + t + b + struct.pack(">I", zlib.crc32(t + b))
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b""))


class Remote:
    def __init__(self, args):
        self.args = args
        cmd = ["ssh", "-T", "-o", "ServerAliveInterval=15", args.host, remote_command(not args.no_sudo)]
        self.proc = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                     stderr=subprocess.PIPE, bufsize=0)
        if not args.no_sudo:
            pw = os.environ.get("ZR_SUDO_PASS") or getpass.getpass(f"sudo password on {args.host}: ")
            self.proc.stdin.write(pw.encode() + b"\n")
        self.replies = queue.Queue()
        threading.Thread(target=self._stderr, daemon=True).start()
        self.info = self._read_reply()
        if self.info is None or self.info[0] != b"INFO":
            raise SystemExit("No answer from the printer agent (wrong sudo password or SSH failure?)")
        self.info = json.loads(self.info[1])
        threading.Thread(target=self._reader, daemon=True).start()

    def _stderr(self):
        for line in self.proc.stderr:
            text = line.decode(errors="replace").rstrip()
            if text and not any(s in text for s in ("post-quantum", "store now", "openssh.com/pq",
                                                    "server may need")):
                print("[printer]", text, file=sys.stderr)

    def _read_exact(self, n):
        buf = b""
        while len(buf) < n:
            chunk = self.proc.stdout.read(n - len(buf))
            if not chunk:
                return None
            buf += chunk
        return buf

    def _read_reply(self):
        head = self._read_exact(8)
        if head is None:
            return None
        tag, length = head[:4], struct.unpack("<I", head[4:])[0]
        payload = self._read_exact(length) if length else b""
        return tag, payload

    def _reader(self):
        while True:
            reply = self._read_reply()
            self.replies.put(reply)
            if reply is None:
                return

    def send(self, line):
        try:
            self.proc.stdin.write(line.encode() + b"\n")
        except OSError:
            pass

    def close(self):
        self.send("Q")
        try:
            self.proc.stdin.close()
            self.proc.wait(timeout=3)
        except Exception:
            self.proc.kill()


class Viewer:
    def __init__(self, remote, args):
        self.r, self.args = remote, args
        i = remote.info
        if i["bpp"] != 32:
            raise SystemExit(f"Only 32 bpp framebuffers are handled (this one: {i['bpp']})")
        self.w, self.h, self.stride = i["w"], i["h"], i["stride"]
        self.scale = args.scale
        self.touch = i.get("touch", False)
        self.xr, self.yr = i.get("xr", [0, self.w - 1]), i.get("yr", [0, self.h - 1])
        self.rgb = None
        self.pending = False
        self.last_request = 0.0
        self.frames, self.fps_t, self.fps = 0, time.monotonic(), 0.0
        self.down = False

        self.root = tk.Tk()
        self.root.title("ZR touchscreen")
        self.label = tk.Label(self.root, bd=0, cursor="hand2" if self.touch else "arrow")
        self.label.pack()
        self.label.bind("<ButtonPress-1>", self.on_down)
        self.label.bind("<B1-Motion>", self.on_move)
        self.label.bind("<ButtonRelease-1>", self.on_up)
        self.label.bind("<MouseWheel>", self.on_wheel)              # Windows, macOS
        self.label.bind("<Button-4>", lambda e: self.swipe(e, +1))  # X11 wheel up
        self.label.bind("<Button-5>", lambda e: self.swipe(e, -1))  # X11 wheel down
        self.root.bind("<Escape>", lambda e: self.quit())
        self.root.bind("<F12>", self.save_png)
        self.root.protocol("WM_DELETE_WINDOW", self.quit)
        if not self.touch:
            print("Touch input not available:", i.get("touch_error", "unknown"), file=sys.stderr)
        self.request()
        self.root.after(10, self.poll)

    # -- frames
    def request(self):
        self.pending = True
        self.last_request = time.monotonic()
        self.r.send("F")

    def poll(self):
        try:
            while True:
                reply = self.r.replies.get_nowait()
                if reply is None:
                    print("Connection to the printer closed.", file=sys.stderr)
                    self.quit()
                    return
                tag, payload = reply
                if tag == b"FRAM":
                    self.show(zlib.decompress(payload))
                self.pending = False
        except queue.Empty:
            pass
        if not self.pending and time.monotonic() - self.last_request >= 1.0 / self.args.fps:
            self.request()
        self.root.after(10, self.poll)

    def show(self, data):
        w, h, s = self.w, self.h, self.stride
        if s != w * 4:
            data = b"".join(data[y * s:y * s + w * 4] for y in range(h))
        rgb = bytearray(w * h * 3)
        rgb[0::3], rgb[1::3], rgb[2::3] = data[2::4], data[1::4], data[0::4]   # BGRA -> RGB
        self.rgb = rgb
        img = tk.PhotoImage(data=b"P6 %d %d 255\n" % (w, h) + bytes(rgb), format="PPM")
        if self.scale > 1:
            img = img.zoom(self.scale)
        self.label.configure(image=img)
        self.label.image = img
        self.frames += 1
        now = time.monotonic()
        if now - self.fps_t >= 1.0:
            self.fps = self.frames / (now - self.fps_t)
            self.frames, self.fps_t = 0, now
            self.root.title(f"ZR touchscreen ({self.args.host}) {self.fps:.1f} frames/s"
                            + ("" if self.touch else " - view only"))

    def save_png(self, _event=None):
        if self.rgb is None:
            return
        name = time.strftime("zr-screen-%Y%m%d-%H%M%S.png")
        with open(name, "wb") as f:
            f.write(png_bytes(self.w, self.h, self.rgb))
        print("Saved", os.path.abspath(name))

    # -- touch
    def to_panel(self, event):
        x = min(max(int(event.x / self.scale), 0), self.w - 1)
        y = min(max(int(event.y / self.scale), 0), self.h - 1)
        tx = self.xr[0] + x * (self.xr[1] - self.xr[0]) // max(self.w - 1, 1)
        ty = self.yr[0] + y * (self.yr[1] - self.yr[0]) // max(self.h - 1, 1)
        return tx, ty

    def on_down(self, event):
        if self.touch:
            self.down = True
            self.r.send("D %d %d" % self.to_panel(event))

    def on_move(self, event):
        if self.touch and self.down:
            self.r.send("M %d %d" % self.to_panel(event))

    def on_up(self, event):
        if self.touch and self.down:
            self.down = False
            self.r.send("M %d %d" % self.to_panel(event))
            self.r.send("U")

    def on_wheel(self, event):
        self.swipe(event, 1 if event.delta > 0 else -1)

    def swipe(self, event, direction, distance=120, steps=8, step_ms=15):
        """Wheel up: drag the content down (finger moves down), like scrolling up."""
        if not self.touch or self.down:
            return
        x, y = self.to_panel(event)
        dy = direction * distance
        y0 = min(max(y - dy // 2, 0), self.h - 1)
        self.r.send(f"D {x} {y0}")
        for i in range(1, steps + 1):
            yi = min(max(y0 + dy * i // steps, 0), self.h - 1)
            self.root.after(i * step_ms, self.r.send, f"M {x} {yi}")
        self.root.after((steps + 1) * step_ms, self.r.send, "U")

    def quit(self):
        if self.down:
            self.r.send("U")
        self.r.close()
        self.root.destroy()

    def run(self):
        self.root.mainloop()


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("host", metavar="HOST",
                    help="printer IP address or host name, optionally user@host (default user: t13dp)")
    ap.add_argument("--scale", type=int, default=1, choices=(1, 2, 3), help="window zoom factor")
    ap.add_argument("--fps", type=float, default=8.0, help="maximum frame requests per second")
    ap.add_argument("--no-sudo", action="store_true", help="run the agent without sudo")
    args = ap.parse_args()
    if "@" not in args.host:
        args.host = "t13dp@" + args.host
    remote = Remote(args)
    Viewer(remote, args).run()


if __name__ == "__main__":
    main()
