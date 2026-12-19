#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
source tools/env.sh
work=$(mktemp -d "$PWD/.range-test.XXXXXXXX")
export TMPDIR="$work"
trap 'kill "$server" 2>/dev/null || true; rm -rf "$work"' EXIT
python3 - "$work" <<'PY' &
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from threading import Barrier
import sys
size = 64*1024*1024+3
gate = Barrier(4, timeout=10)
class Test(BaseHTTPRequestHandler):
    def do_HEAD(self):
        self.send_response(200)
        self.send_header("Content-Length", str(size))
        self.send_header("ETag", '"test"')
        self.send_header("Accept-Ranges", "bytes")
        self.end_headers()
    def do_GET(self):
        assert self.headers['If-Range']=='"test"'
        left,right=map(int,self.headers['Range'][6:].split('-'))
        gate.wait() # Fail if requests are serialized.
        self.send_response(206)
        self.send_header("Content-Length", str(right-left+1))
        self.send_header("Content-Range",f"bytes {left}-{right}/{size}")
        self.send_header("ETag", '"test"')
        self.end_headers()
        payload=bytes(range(256))*4096
        while left<=right:
            start=left%256
            part=payload[start:start+right-left+1]
            self.wfile.write(part)
            left+=len(part)
http=ThreadingHTTPServer(("127.0.0.1",0), Test)
Path(sys.argv[1],"port").write_text(str(http.server_port))
http.serve_forever()
PY
server=$!
for i in {1..50}; do [[ -s "$work/port" ]] && break; sleep .05; done
export PORT=$(cat "$work/port")
{
    cat Sources/Library/DownloadRanges.swift
    cat <<'SWIFT'
let environment = ProcessInfo.processInfo.environment
let directory = URL(fileURLWithPath: environment["TMPDIR"]!)
let url = URL(string: "http://127.0.0.1:" + environment["PORT"]! + "/video")!
let plan = await DownloadRanges.probe(url, cellular: true)!
let bad = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
precondition(!plan.accepts(bad, slot: 0, length: plan.size))
let changed = HTTPURLResponse(url: url, statusCode: 206, httpVersion: nil,
    headerFields: ["Content-Range":"bytes 0-16777215/67108867", "ETag":"\"changed\""])!
precondition(!plan.accepts(changed, slot: 0, length: 16777216))
try await withThrowingTaskGroup(of: Void.self) { group in
    for slot in DownloadRanges.slots {
        group.addTask {
            let (path, response) = try await URLSession.shared.download(for: plan.request(url, slot: slot, cellular: true))
            let bytes = try FileManager.default.attributesOfItem(atPath: path.path)[.size] as! NSNumber
            precondition(plan.accepts(response as! HTTPURLResponse, slot: slot, length: bytes.int64Value))
            try FileManager.default.moveItem(at: path, to: plan.part(slot, in: directory))
        }
    }
    try await group.waitForAll()
}
precondition(plan.completed(in: directory).count == 4)
let combined = try await plan.assemble(in: directory)
let input = try FileHandle(forReadingFrom: combined)
let sample = Data((0..<65536).map { UInt8(truncatingIfNeeded: $0) })
var length = 0
while let block = try input.read(upToCount: sample.count), !block.isEmpty {
    precondition(block == sample.prefix(block.count))
    length += block.count
}
precondition(length == plan.size)
plan.clean(in: directory)
precondition(plan.completed(in: directory).isEmpty)
print("PASS: four concurrent HTTP ranges, validators, exact join of 67,108,867 bytes and cleanup")
SWIFT
} | swift -
