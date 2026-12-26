"""Send synthetic local log streams and verify cross-service retrieval through Loki."""
import json
import time
import urllib.request
import urllib.parse
import uuid

marker = "sidecar-" + str(uuid.uuid4())
services = {"main", "integrations", "domains", "admin", "leads", "ai", "rql", "time"}
for service in services:
    stream = {"stream": {"service_name":service, "environment":"test"},
              "values":[[str(time.time_ns()), json.dumps({"event":marker, "level":"INFO"})]]}
    request = urllib.request.Request("http://127.0.0.1:3500/loki/api/v1/push",
        data=json.dumps({"streams":[stream]}).encode(), headers={"Content-Type":"application/json"})
    with urllib.request.urlopen(request, timeout=4) as response:
        assert response.status==204
def query(environment):
    params = urllib.parse.urlencode({"query":'{environment="'+environment+'"} |= "'+marker+'"', "since":"5m"})
    with urllib.request.urlopen("http://127.0.0.1:3100/loki/api/v1/query_range?"+params, timeout=5) as response:
        return json.load(response)["data"]["result"]
for attempt in range(15):
    result = query("test")
    if len(result) == len(services):
        break
    time.sleep(1)
assert {r["stream"]["service_name"] for r in result} == services
assert all(len(r["values"]) == 1 for r in result)
assert not query("local")
print("Retrieved one matching event from each of eight synthetic service streams")
