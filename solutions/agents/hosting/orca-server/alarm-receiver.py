import sys
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path

received = Path(sys.argv[1])


class Receiver(BaseHTTPRequestHandler):
    def do_POST(self):
        body = self.rfile.read(int(self.headers["Content-Length"])).decode()
        with received.open("a") as log:
            log.write(body + "\n")
        self.send_response(200)
        self.end_headers()


server = HTTPServer(("127.0.0.1", 0), Receiver)
received.with_suffix(".port").write_text(str(server.server_port))
server.serve_forever()
