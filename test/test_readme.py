#!/usr/bin/env python3
"""The README install snippet: it loads Rex's config cleanly with and without
the optional config.lua. The test extracts the fenced `lua` block that calls
`rex-stack-icon.init` from README.md, strips the numbered list's three-space
indentation, and runs it under LUA_BIN (Lua 5.1, default `lua`) with a stub
`rex-stack-icon/init` module, so it sees what the snippet passes to `setup`.
Each case uses its own isolated HOME.

    LUA_BIN=lua python3 -m unittest discover -s test
"""

import os
import re
import subprocess
import unittest

import support

README = os.path.join(support.ROOT, "README.md")


def readme_setup_snippet():
    """The fenced `lua` block from README.md that calls rex-stack-icon.init,
    with its three-space list indentation removed."""
    with open(README, encoding="utf-8") as handle:
        text = handle.read()
    for block in re.findall(r"^   ```lua\n(.*?)^   ```$", text, re.MULTILINE | re.DOTALL):
        if "rex-stack-icon.init" in block:
            return "\n".join(line[3:] if line.startswith("   ") else line for line in block.splitlines())
    raise AssertionError("no lua block calling rex-stack-icon.init in README.md")


class ReadmeTest(unittest.TestCase):
    def test_the_install_snippet_loads_the_optional_config(self):
        snippet = readme_setup_snippet()
        cases = [
            ("no config.lua", None, "setup:nil:nil"),
            ("config.lua with icons = emoji", 'return { icons = "emoji" }\n', "setup:table:emoji"),
        ]
        for name, config, expected in cases:
            with self.subTest(name):
                work = support.workdir(self, "stack-icon-readme.")
                home = os.path.join(work, "home")
                os.makedirs(home)
                if config is not None:
                    support.write(os.path.join(support.config_dir(home), "config.lua"), config)

                module_root = os.path.join(work, "modules")
                support.write(
                    os.path.join(module_root, "rex-stack-icon", "init.lua"),
                    "return {\n"
                    "    setup = function(options)\n"
                    '        local icons = "nil"\n'
                    '        if type(options) == "table" then\n'
                    "            icons = tostring(options.icons)\n"
                    "        end\n"
                    '        print("setup:" .. type(options) .. ":" .. icons)\n'
                    "    end,\n"
                    "}\n",
                )
                runner = os.path.join(work, "runner.lua")
                support.write(
                    runner,
                    'package.path = "%s/?.lua;" .. package.path\n%s\n' % (module_root, snippet),
                )

                done = subprocess.run(
                    [os.environ.get("LUA_BIN") or "lua", runner],
                    stdout=subprocess.PIPE,
                    stderr=subprocess.PIPE,
                    env=support.environment(home),
                    timeout=60,
                )

                self.assertEqual(done.returncode, 0, done.stderr.decode("utf-8"))
                self.assertEqual(done.stdout.decode("utf-8"), expected + "\n")


if __name__ == "__main__":
    unittest.main()
