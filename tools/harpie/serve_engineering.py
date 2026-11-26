"""Serve a local VTX Engineering Inspection checkout with the offline test bench."""

from __future__ import annotations

import argparse
from functools import partial
from http import HTTPStatus
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import tempfile
from urllib.parse import urlsplit
import webbrowser

import mujoco

from run_component_assembly import run_assembly, unique_keys, whole_number


BENCH_XML = Path(__file__).with_name("engineering_bench.xml")
BENCH_DEMO = Path(__file__).with_name("engineering_bench_demo.json")
BENCH_ROUTE = "/api/engineering/bench"
RUN_ROUTE = "/api/engineering/run"
MAX_STEPS = 2000
MAX_COMPONENTS = 8
MAX_REQUEST_BYTES = 64 * 1024


def bench_info() -> dict:
    model = mujoco.MjModel.from_xml_path(str(BENCH_XML))
    return {
        "sites": [model.site(index).name for index in range(model.nsite)],
        "demo": json.loads(BENCH_DEMO.read_bytes()),
        "maxSteps": MAX_STEPS,
        "maxComponents": MAX_COMPONENTS,
        "timestep_s": model.opt.timestep,
    }


class EngineeringHandler(SimpleHTTPRequestHandler):
    def __init__(self, *args, directory, results_dir, bench, **kwargs):
        self.results_dir = results_dir
        self.bench = bench
        super().__init__(*args, directory=directory, **kwargs)

    def _reply_json(self, status: HTTPStatus, value: dict) -> None:
        payload = json.dumps(value, ensure_ascii=False, allow_nan=False).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(payload)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(payload)

    def _valid_origin(self) -> bool:
        authority = f"127.0.0.1:{self.server.server_port}"
        host = self.headers.get("Host")
        origin = self.headers.get("Origin")
        return host == authority and (origin is None or origin == f"http://{authority}")

    def do_GET(self) -> None:
        if not self._valid_origin():
            self.send_error(HTTPStatus.FORBIDDEN)
        elif urlsplit(self.path).path == BENCH_ROUTE:
            self._reply_json(HTTPStatus.OK, self.bench)
        else:
            super().do_GET()

    def do_POST(self) -> None:
        if not self._valid_origin():
            self._reply_json(HTTPStatus.FORBIDDEN, {"error": "The solver only accepts same-origin loopback requests."})
            return
        if urlsplit(self.path).path != RUN_ROUTE:
            self._reply_json(HTTPStatus.NOT_FOUND, {"error": "Unknown solver route."})
            return
        if self.headers.get_content_type() != "application/json":
            self._reply_json(HTTPStatus.UNSUPPORTED_MEDIA_TYPE, {"error": "Send the assembly as JSON."})
            return
        try:
            length = int(self.headers.get("Content-Length", ""))
            if not 0 < length <= MAX_REQUEST_BYTES:
                raise ValueError("Assembly request must be nonempty and at most 64 KiB.")
            payload = self.rfile.read(length)
            assembly = json.loads(payload, object_pairs_hook=unique_keys)
            if not isinstance(assembly, dict):
                raise ValueError("Assembly must be a JSON object.")
            steps = assembly.get("steps")
            components = assembly.get("components")
            if not whole_number(steps) or not 1 <= steps <= MAX_STEPS:
                raise ValueError(f"Bench steps must be an integer from 1 to {MAX_STEPS}.")
            if not isinstance(components, list) or not 1 <= len(components) <= MAX_COMPONENTS:
                raise ValueError(f"Bench must contain 1 to {MAX_COMPONENTS} components.")
            run_dir = Path(tempfile.mkdtemp(prefix="bench-", dir=self.results_dir))
            assembly_path = run_dir / "assembly.json"
            assembly_path.write_bytes(payload)
            report = run_assembly(BENCH_XML, assembly_path, record_loads=True)
            receipt = json.dumps(report, indent=2, ensure_ascii=False, allow_nan=False) + "\n"
            (run_dir / "receipt.json").write_text(receipt, encoding="utf-8")
        except (ValueError, RuntimeError, OverflowError) as exc:
            self._reply_json(HTTPStatus.BAD_REQUEST, {"error": str(exc)})
            return
        except OSError:
            self._reply_json(HTTPStatus.INTERNAL_SERVER_ERROR, {"error": "The bench could not write its run receipt."})
            return
        self._reply_json(HTTPStatus.OK, report)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--site-dist", type=Path, required=True, help="Inspection Site static output directory")
    parser.add_argument("--results", type=Path, required=True, help="Directory for isolated bench input and receipts")
    parser.add_argument("--port", type=int, default=0, help="Loopback port. Use 0 for an available port.")
    parser.add_argument("--open", action="store_true", help="Open the bench in the default browser after starting.")
    args = parser.parse_args()
    site_dist = args.site_dist.resolve()
    if not (site_dist / "index.html").is_file():
        parser.error("--site-dist must contain the inspection site's index.html")
    results = args.results.resolve()
    if results.is_relative_to(site_dist):
        parser.error("--results must be outside the served static directory")
    results.mkdir(parents=True, exist_ok=True)
    handler = partial(EngineeringHandler, directory=str(site_dist), results_dir=results, bench=bench_info())
    with ThreadingHTTPServer(("127.0.0.1", args.port), handler) as server:
        url = f"http://127.0.0.1:{server.server_port}/#engineering"
        print(url, flush=True)
        if args.open:
            webbrowser.open(url)
        try:
            server.serve_forever()
        except KeyboardInterrupt:
            pass


if __name__ == "__main__":
    main()
