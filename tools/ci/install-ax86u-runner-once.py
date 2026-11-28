#!/usr/bin/env python3
"""Install the opt-in RT-AX86U diagnostic loader in the staged root filesystem."""

import argparse
from hashlib import sha256
from pathlib import Path
import re
from shlex import quote
from shutil import copyfile

from ax86u_runner_mailbox_probe import load_driver_patcher, runner_image


def install(root, kernel):
    module_path = f"/lib/modules/{kernel}/extra/rdpa.ko"
    module = (root / module_path[1:]).read_bytes()
    patcher = load_driver_patcher()
    elf = patcher.ElfFile(module)
    if "__this_module" not in elf.symbols or module.endswith(b"~Module signature appended~\n"):
        raise ValueError("Expected an unsigned linked RDPA module")
    symbol, offset, _ = runner_image(elf, "D")
    if offset % 16:
        raise ValueError("Runner D file offset is not 16-byte aligned")
    for relocation in elf.relocations:
        if relocation.section_index == symbol.section_index:
            width = patcher.relocation_width(relocation.type)
            if width and (relocation.offset < symbol.value + symbol.size
                          and relocation.offset + width > symbol.value):
                raise ValueError("A module relocation overlaps Runner D")

    scripts = root / "rom/etc/init.d"
    entry = scripts / "bcm-base-drivers.sh"
    load = f"insmod {quote(module_path)}"
    loader = "/rom/etc/init.d/ax86u-runner-once.sh"
    start = f"{loader} {quote(module_path)} {sha256(module).hexdigest()} {offset // 16}"
    content, matches = re.subn(
        rf"^{re.escape(load)}[ \t]*$", f"if ! {start}; then\n    {load}\nfi",
        entry.read_text(), flags=re.MULTILINE,
    )
    if matches != 1:
        raise ValueError("Expected one RDPA load in the base driver boot script")

    helper = root / loader[1:]
    copyfile(Path(__file__).with_name("ax86u-runner-once.sh"), helper)
    helper.chmod(0o755)
    entry.write_text(content)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path)
    parser.add_argument("kernel")
    args = parser.parse_args()
    try:
        install(args.root, args.kernel)
    except (OSError, ValueError) as error:
        parser.exit(1, f"{error}\n")


if __name__ == "__main__":
    main()
