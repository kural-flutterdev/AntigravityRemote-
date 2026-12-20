import ctypes
import hashlib
import io
import json
import struct
import sys
import threading
import time

try:
    import psutil
    import win32gui
    import win32process
except Exception:
    psutil = None
    win32gui = None
    win32process = None

from PIL import ImageGrab

try:
    ctypes.windll.shcore.SetProcessDpiAwareness(2)
except Exception:
    try:
        ctypes.windll.user32.SetProcessDPIAware()
    except Exception:
        pass


state = {
    "fps": 4.0,
    "width": 960,
    "quality": 65,
    "target": "antigravity",  # "antigravity" or "desktop"
    "running": True,
    "force_next": True,
}
state_lock = threading.Lock()


def stdin_listener():
    for raw_line in sys.stdin:
        line = raw_line.strip()
        if not line:
            continue
        try:
            cmd = json.loads(line)
        except Exception:
            continue
        with state_lock:
            if "fps" in cmd:
                state["fps"] = max(0.5, min(12.0, float(cmd["fps"])))
            if "width" in cmd:
                state["width"] = max(360, min(1920, int(cmd["width"])))
            if "quality" in cmd:
                state["quality"] = max(30, min(92, int(cmd["quality"])))
            if "target" in cmd and cmd["target"] in ("antigravity", "desktop"):
                state["target"] = cmd["target"]
            if cmd.get("force"):
                state["force_next"] = True
            if cmd.get("stop"):
                state["running"] = False
                break
    # Stop capture loop cleanly if parent process closes stdin
    with state_lock:
        state["running"] = False


def find_antigravity_window():
    if not win32gui or not win32process or not psutil:
        return None
    candidates = []

    def enum_cb(hwnd, _):
        if not win32gui.IsWindowVisible(hwnd) or win32gui.IsIconic(hwnd):
            return
        title = win32gui.GetWindowText(hwnd) or ""
        if not title:
            return
        try:
            _, pid = win32process.GetWindowThreadProcessId(hwnd)
            proc_name = psutil.Process(pid).name().lower()
        except Exception:
            return
        if "antigravity" in proc_name:
            rect = win32gui.GetWindowRect(hwnd)
            w = rect[2] - rect[0]
            h = rect[3] - rect[1]
            if w > 240 and h > 180:
                candidates.append((w * h, hwnd, title, rect))

    try:
        win32gui.EnumWindows(enum_cb, None)
    except Exception:
        return None

    if not candidates:
        return None
    candidates.sort(key=lambda x: x[0], reverse=True)
    _, hwnd, title, rect = candidates[0]
    return {"hwnd": hwnd, "title": title, "rect": rect}


def clamp_bbox(rect):
    screen_w = ctypes.windll.user32.GetSystemMetrics(0)
    screen_h = ctypes.windll.user32.GetSystemMetrics(1)
    left = max(0, min(screen_w - 10, int(rect[0])))
    top = max(0, min(screen_h - 10, int(rect[1])))
    right = max(left + 10, min(screen_w, int(rect[2])))
    bottom = max(top + 10, min(screen_h, int(rect[3])))
    return (left, top, right, bottom)


def capture_loop():
    out = sys.stdout.buffer
    last_hash = None
    last_sent_at = 0.0

    while True:
        with state_lock:
            if not state["running"]:
                break
            fps = state["fps"]
            max_width = state["width"]
            quality = state["quality"]
            target = state["target"]
            force_next = state["force_next"]
            state["force_next"] = False

        t0 = time.time()
        meta = {
            "target": target,
            "fallback": False,
            "windowTitle": "Desktop",
            "ts": int(t0 * 1000),
        }

        bbox = None
        if target == "antigravity":
            win = find_antigravity_window()
            if win:
                bbox = clamp_bbox(win["rect"])
                meta["windowTitle"] = win["title"]
            elif win32gui:
                meta["fallback"] = True
                meta["windowTitle"] = "Desktop (Antigravity minimized/hidden)"
            else:
                meta["fallback"] = True
                meta["windowTitle"] = "Desktop"

        try:
            img = ImageGrab.grab(bbox=bbox)
            if img.width > max_width:
                new_h = max(1, int(max_width * img.height / img.width))
                img = img.resize((max_width, new_h))

            meta["width"] = img.width
            meta["height"] = img.height

            raw_digest = hashlib.md5(img.resize((64, 36)).tobytes()).hexdigest()
            now = time.time()
            if not force_next and raw_digest == last_hash and (now - last_sent_at) < 2.5:
                elapsed = now - t0
                sleep_time = max(0.02, (1.0 / fps) - elapsed)
                time.sleep(sleep_time)
                continue

            buf = io.BytesIO()
            img.convert("RGB").save(buf, format="JPEG", quality=quality, optimize=False)
            jpeg_bytes = buf.getvalue()

            last_hash = raw_digest
            last_sent_at = now

            meta_bytes = json.dumps(meta, separators=(",", ":")).encode("utf-8")
            header = struct.pack(">II", len(meta_bytes), len(jpeg_bytes))
            out.write(header)
            out.write(meta_bytes)
            out.write(jpeg_bytes)
            out.flush()
        except Exception as exc:
            err_meta = json.dumps({"error": str(exc), "ts": int(time.time() * 1000)}).encode("utf-8")
            out.write(struct.pack(">II", len(err_meta), 0))
            out.write(err_meta)
            out.flush()
            time.sleep(0.5)
            continue

        elapsed = time.time() - t0
        sleep_time = max(0.02, (1.0 / fps) - elapsed)
        time.sleep(sleep_time)


if __name__ == "__main__":
    t = threading.Thread(target=stdin_listener, daemon=True)
    t.start()
    capture_loop()
