#!/usr/bin/env python3
"""Query the private local Loki API, or an authenticated Grafana tunnel."""
import argparse
import datetime
import json
import os
import urllib.parse
import urllib.request

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("service", choices=("main", "integrations", "leads", "domains", "admin", "ai", "rql", "time", "all"))
parser.add_argument("--environment", choices=("local", "test", "dev", "prod"), default="local")
parser.add_argument("--minutes", type=int, default=15)
parser.add_argument("--limit", type=int, default=100)
parser.add_argument("--contains")
parser.add_argument("--grafana", action="store_true", help="use a local Grafana tunnel and GRAFANA_TOKEN")
args = parser.parse_args()
if not 1 <= args.limit <= 1000 or not 1 <= args.minutes <= 10080:
    parser.error("Choose 1–1000 lines over 1–10080 minutes")
query = '{environment="' + args.environment + '"'
if args.service != "all":
    query += ',service_name="' + args.service + '"'
query += '}'
if args.contains:
    query += ' |= ' + json.dumps(args.contains)
params = urllib.parse.urlencode({"query": query, "since": f"{args.minutes}m", "direction": "backward", "limit": args.limit})
base = "http://127.0.0.1:3100"
headers = {}
if args.grafana:
    base = "http://127.0.0.1:3000/api/datasources/proxy/uid/workwife-loki"
    headers["Authorization"] = "Bearer " + os.environ["GRAFANA_TOKEN"]
request = urllib.request.Request(base + "/loki/api/v1/query_range?" + params, headers=headers)
with urllib.request.urlopen(request, timeout=15) as response:
    streams = json.load(response)["data"]["result"]
rows = [(t, stream["stream"].get("service_name"), line) for stream in streams for t, line, *_ in stream["values"]]
for stamp, service, line in sorted(rows):
    when = datetime.datetime.fromtimestamp(int(stamp) / 1e9, datetime.timezone.utc)
    print(when.isoformat(timespec="milliseconds"), service, line)
