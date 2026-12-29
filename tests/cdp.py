"""Runs JavaScript in the TabScreen page on the tablet, over USB debugging, and prints the result.
Usage: python3 tests/cdp.py 'expression'   (only ever touches TabScreen's own tabs)"""
import base64, json, os, socket, struct, subprocess, sys, urllib.request
adb = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../tools/adb")
subprocess.run([adb, "forward", "tcp:9333", "localabstract:chrome_devtools_remote"], check=True, stdout=subprocess.DEVNULL)
tabs = [t for t in json.load(urllib.request.urlopen("http://127.0.0.1:9333/json", timeout=5)) if ":878" in t["url"] and t["title"] == "TabScreen"]
if not tabs: sys.exit("no TabScreen tab")
def call(tab, expr, touches=None):
    s = socket.create_connection(("127.0.0.1", 9333), 5); s.settimeout(15)
    s.sendall(f"GET /devtools/page/{tab['id']} HTTP/1.1\r\nHost: 127.0.0.1:9333\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Key: {base64.b64encode(os.urandom(16)).decode()}\r\n\r\n".encode())
    f = s.makefile("rb")
    while f.readline().strip(): pass
    b = json.dumps({"id": 1, "method": "Runtime.evaluate", "params": {"expression": expr, "awaitPromise": True, "returnByValue": True, "userGesture": True}}).encode()
    n = len(b); s.sendall(b"\x81" + (bytes([0x80 | n]) if n < 126 else b"\xfe" + struct.pack(">H", n)) + b"\0\0\0\0" + b)
    if touches:     # real two-finger input, as Chrome would get it from the screen
        import time
        for i, (kind, pts) in enumerate(touches):
            b = json.dumps({"id": 100 + i, "method": "Input.dispatchTouchEvent", "params": {"type": kind, "touchPoints": [{"x": x, "y": y, "id": n} for n, (x, y) in enumerate(pts)]}}).encode()
            s.sendall(b"\x81\xfe" + struct.pack(">H", len(b)) + b"\0\0\0\0" + b); time.sleep(0.016)
    while True:
        f.read(1); n = f.read(1)[0] & 127
        if n == 126: n = struct.unpack(">H", f.read(2))[0]
        elif n == 127: n = struct.unpack(">Q", f.read(8))[0]
        r = json.loads(f.read(n))
        if r.get("id") == 1: return r["result"].get("exceptionDetails", {}).get("text") or r["result"]["result"].get("value")
# "scroll" swipes two fingers up by 200 points, then holds before lifting so there is no glide.
swipe = [("touchStart", [(500, 500)]), ("touchStart", [(500, 500), (600, 500)])] + [("touchMove", [(500, 500 - i * 10), (600, 500 - i * 10)]) for i in range(1, 21)] + [("touchMove", [(500, 300), (600, 300)])] * 12 + [("touchEnd", [])]
tap = [("touchStart", [(700, 400)]), ("touchEnd", [])]
grab = [("touchStart", [(300, 300)])] + [("touchMove", [(300 + i * 15, 300)]) for i in range(1, 15)] + [("touchMove", [(510, 300)])] * 150 + [("touchEnd", [])]     # held about 3 s
gestures = {"scroll": swipe, "double": tap + tap, "grab": grab}
for t in tabs:
    try:
        if call(t, "document.visibilityState") == "visible": print(call(t, "'sent'", gestures[sys.argv[1]]) if sys.argv[1] in gestures else call(t, sys.argv[1])); break
    except Exception as e: print("tab error:", e)
else: print("no visible TabScreen tab among", len(tabs))
