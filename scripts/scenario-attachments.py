"""TKL-751: names each exported scenario attachment after the scenario ("1.4 typical - designer prompt.txt")."""
import json
import os
import re
import shutil
import sys


def rename(raw, out):
    with open(os.path.join(raw, "manifest.json")) as f:
        manifest = json.load(f)
    written = []
    for test in manifest:
        for attachment in test.get("attachments", []):
            name = attachment["suggestedHumanReadableName"]
            # Xcode appends "_<index>_<UUID>" before the extension.
            name = re.sub(r"_\d+_[0-9A-F-]{36}(\.\w+)$", r"\1", name)
            shutil.copy(os.path.join(raw, attachment["exportedFileName"]), os.path.join(out, name))
            written.append(name)
    return sorted(written)


if __name__ == "__main__":
    names = rename(sys.argv[1], sys.argv[2])
    print(f"{len(names)} designer prompts in {sys.argv[2]}/")
