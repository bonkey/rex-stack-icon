"""Decode JSON for the Lua 5.1 Rex stub."""

import json
import sys


def lua(value):
    if value is None:
        return "nil"
    if isinstance(value, bool):
        return "true" if value else "false"
    if isinstance(value, str):
        return '"' + "".join(f"\\{byte:03d}" for byte in value.encode()) + '"'
    if isinstance(value, list):
        value = dict(enumerate(value, 1))
    if isinstance(value, dict):
        return "{" + ",".join(f"[{lua(k)}]={lua(v)}" for k, v in value.items()) + "}"
    return repr(value)


try:
    print("return " + lua(json.loads(sys.argv[1])))
except json.JSONDecodeError:
    sys.exit(1)
