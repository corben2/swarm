"""A minimal MCP server over stdio, for tests. Tools: echo, fail."""
import json
import sys

TOOLS = [
    {
        "name": "echo",
        "description": "Echo the text back",
        "inputSchema": {"type": "object", "properties": {"text": {"type": "string"}}, "required": ["text"]},
    },
    {"name": "fail", "description": "Always fails", "inputSchema": {"type": "object", "properties": {}}},
]


def reply(id, result=None, error=None):
    message = {"jsonrpc": "2.0", "id": id}
    if error:
        message["error"] = error
    else:
        message["result"] = result
    sys.stdout.write(json.dumps(message) + "\n")
    sys.stdout.flush()


for line in sys.stdin:
    line = line.strip()
    if not line:
        continue
    message = json.loads(line)
    method, id = message.get("method"), message.get("id")
    if id is None:
        continue  # a notification
    if method == "initialize":
        reply(id, {
            "protocolVersion": message["params"]["protocolVersion"],
            "capabilities": {"tools": {}},
            "serverInfo": {"name": "fake", "version": "1.0"},
        })
    elif method == "tools/list":
        reply(id, {"tools": TOOLS})
    elif method == "tools/call":
        name = message["params"]["name"]
        args = message["params"].get("arguments") or {}
        if name == "echo":
            reply(id, {"content": [{"type": "text", "text": "echo: " + args.get("text", "")}]})
        else:
            reply(id, {"content": [{"type": "text", "text": "it failed"}], "isError": True})
    elif method == "ping":
        reply(id, {})
    else:
        reply(id, error={"code": -32601, "message": "method not found: " + str(method)})
