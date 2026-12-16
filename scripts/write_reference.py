#!/usr/bin/env python3
"""Writes the generated command reference from the built CLI (make reference): the block between the markers of
CLI_REFERENCE.md and docs/man/azu.1. spec/azu_cli/commands/reference_spec.cr fails when they differ from the commands."""
import pathlib
import subprocess
import sys

root = pathlib.Path(__file__).resolve().parent.parent
azu = sys.argv[1] if len(sys.argv) > 1 else str(root / "bin" / "azu")


def generated(fmt):
    return subprocess.run([azu, "commands", "--format", fmt], capture_output=True, text=True, check=True).stdout


block = generated("markdown")
begin, end = block.splitlines()[0], block.rstrip().splitlines()[-1]
reference = root / "CLI_REFERENCE.md"
document = reference.read_text()
if begin not in document or end not in document:
    sys.exit(f"CLI_REFERENCE.md has no generated block ({begin})")
start, finish = document.index(begin), document.index(end) + len(end)
reference.write_text(document[:start] + block.rstrip("\n") + document[finish:])
(root / "docs" / "man" / "azu.1").write_text(generated("man"))
print("wrote CLI_REFERENCE.md and docs/man/azu.1")
