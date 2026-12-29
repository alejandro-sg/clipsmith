"""Stand-in for llama-server. FAKE_MODE picks its behaviour."""

import http.server
import json
import os
import sys

MODE = os.environ.get("FAKE_MODE", "ok")
RECORD = os.environ["FAKE_RECORD"]
OFFSET = 128256
KEY = os.environ.get("LLAMA_API_KEY")
NOTES = [0, 10050, 11000 + 60, 50, 10050, 11000 + 128 * 128 + 36]


class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def reply(self, body, status=200):
        data = json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def stream(self, tokens):
        self.send_response(200)
        self.end_headers()
        if MODE == "crash":
            self.wfile.write(b"data: " + json.dumps({"tokens": tokens[:3], "stop": False}).encode() + b"\n\n")
            self.wfile.flush()
            os._exit(1)
        if MODE == "odd":
            self.wfile.write(b'data: {"error": {"code": 500, "message": "odd text"}}\n\n')
            return
        for i in range(0, len(tokens), 2):
            new = tokens[i : i + 2]
            # Like llama-server with n_probs: the chosen token, and one an unlikely step above it.
            tops = [{"top_probs": [{"id": t, "prob": 0.75}, {"id": t + 1, "prob": 0.25}]} for t in new]
            self.wfile.write(b"data: " + json.dumps({"tokens": new, "completion_probabilities": tops, "stop": False}).encode() + b"\n\n")
        self.wfile.write(b'data: {"tokens": [], "stop": true}\n\n')

    def refused(self):
        if MODE == "open" or (KEY and self.headers["Authorization"] == f"Bearer {KEY}"):
            return False
        self.reply({"error": "no key"}, 401)
        return True

    def do_GET(self):
        if self.path == "/health" or not self.refused():
            self.reply({"status": "ok"})

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        with open(RECORD, "a") as f:
            f.write(json.dumps({"path": self.path, "body": body}) + "\n")
        if self.refused():
            return
        if self.path == "/tokenize":
            self.reply({"tokens": [128000, 1, 2]})
        elif MODE == "error":
            self.reply({"error": "boom"}, 500)
        elif body.get("stream"):
            self.stream([5, 6, 7] if MODE == "text" else [t + OFFSET for t in NOTES])
        elif MODE == "text":
            self.reply({"tokens": [5, 6, 7], "timings": {}})
        else:
            tokens = [t + OFFSET for t in NOTES] + [128001]
            self.reply({"tokens": tokens, "timings": {"predicted_per_second": 100.0}})


if MODE == "die":
    print("cannot load model", file=sys.stderr)
    sys.exit(3)
with open(RECORD, "a") as f:
    f.write(json.dumps({"pid": os.getpid(), "argv": sys.argv[1:]}) + "\n")
port = int(sys.argv[sys.argv.index("--port") + 1])
http.server.HTTPServer(("127.0.0.1", port), Handler).serve_forever()
