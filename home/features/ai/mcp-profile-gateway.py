# /// script
# requires-python = ">=3.13"
# dependencies = ["fastmcp==@fastmcpVersion@"]
# ///
import json
import os
import sys

from fastmcp.server.providers.proxy import FastMCPProxy, StatefulProxyClient

manifest_path, profile_name = sys.argv[1], sys.argv[2]

with open(manifest_path) as f:
    config = json.load(f)

for entry in config.get("mcpServers", {}).values():
    inherit_env = entry.pop("inheritEnv", [])
    bearer_var = entry.pop("bearerTokenEnvVar", None)

    if inherit_env:
        env = dict(entry.get("env") or {})
        for var in inherit_env:
            if var in os.environ:
                env[var] = os.environ[var]
        entry["env"] = env

    if bearer_var:
        headers = dict(entry.get("headers") or {})
        headers["Authorization"] = "Bearer " + os.environ.get(bearer_var, "")
        entry["headers"] = headers

client = StatefulProxyClient(config)
FastMCPProxy(client_factory=client.new_stateful, name=profile_name).run()
