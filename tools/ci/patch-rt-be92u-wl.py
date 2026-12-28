#!/usr/bin/env python3
"""Fix undecryptable broadcast/multicast after group key rotation on RT-BE92U.

Broadcom's wl driver (25.438.64, SDK 6.2.0) keeps the broadcast TX key slot in
two places: a shared memory table, used while a client on the radio is in power
save, and the link entry of the broadcast station, used when every client is
awake. On core revisions above 0x84, wlc_keymgmt_set_bss_tx_key_id() updates only
the shared memory table when the group key moves between key index 1 and 2.
Broadcast frames sent while every client is awake then use the stale slot, no
client can decrypt them, and ARP and mDNS fail until the key index moves back.

The driver is only available as an object file, so eight instructions of that
function are changed in place. After the shared memory update it now also calls
wlc_ratelinkmem_update_link_entry(), as it already does for older cores:

  +0x298          tail merged with the identical one at +0x1b4 (frees two slots)
  +0x29c, +0x2a0  reload wlc and enter the existing link entry update at +0x19c
  +0x3a4..+0x3c4  hold the key slot in x22 rather than x20, so x20 (bsscfg)
                  is still valid for that call
  +0x3e8          continue at +0x29c instead of returning

Usage:
  patch-rt-be92u-wl.py apply  <wl.o>    patch in place, no-op if already patched
  patch-rt-be92u-wl.py verify <wl.ko>   check that a built module has the fix
"""

import hashlib
import struct
import sys

STOCK_SHA256 = "b33d48d78f89ef85f244537f23ef5912d010bb0ac9c6b29403d3380d1e5d3988"
FIXED_SHA256 = "7e97145d473348454a4c9f118ed425cf909378e055c70e4eebb65c47ef62316c"

# (file offset in wl.o, stock instruction, fixed instruction)
PATCH = (
    (0x28A7E8, 0xA9425BF5, 0x17FFFFC7),  # +0x298 ldp x21,x22,[sp,#0x20] -> b +0x1b4
    (0x28A7EC, 0x52800000, 0xF9400660),  # +0x29c mov w0,#0              -> ldr x0,[x19,#8]
    (0x28A7F0, 0xF9401BF7, 0x17FFFFBF),  # +0x2a0 ldr x23,[sp,#0x30]     -> b +0x19c
    (0x28A8F4, 0x794062B4, 0x794062B6),  # +0x3a4 ldrh w20,...           -> ldrh w22,...
    (0x28A8F8, 0x531C2694, 0x531C26D6),  # +0x3a8 ubfiz w20,w20,...      -> ubfiz w22,w22,...
    (0x28A8FC, 0x2A020294, 0x2A0202D6),  # +0x3ac orr w20,w20,w2         -> orr w22,w22,w2
    (0x28A914, 0x2A1403E2, 0x2A1603E2),  # +0x3c4 mov w2,w20             -> mov w2,w22
    (0x28A938, 0x17FFFFAC, 0x17FFFFAD),  # +0x3e8 b +0x298               -> b +0x29c
)
# Runs of adjacent patched instructions, used to recognise the code in wl.ko.
RUNS = (PATCH[0:3], PATCH[3:6])


def digest(data):
    return hashlib.sha256(data).hexdigest()


def apply(path):
    with open(path, "rb") as f:
        data = bytearray(f.read())
    found = digest(data)
    if found == FIXED_SHA256:
        print(f"{path}: already patched")
        return
    if found != STOCK_SHA256:
        sys.exit(
            f"{path}: unexpected driver {found}. The prebuilt changed: check whether "
            "Broadcom fixed the bug, then drop or redo this patch."
        )
    for offset, stock, fixed in PATCH:
        if struct.unpack_from("<I", data, offset)[0] != stock:
            sys.exit(f"{path}: unexpected instruction at {offset:#x}")
        struct.pack_into("<I", data, offset, fixed)
    if digest(data) != FIXED_SHA256:
        sys.exit(f"{path}: patched driver has an unexpected checksum")
    with open(path, "wb") as f:
        f.write(data)
    print(f"{path}: group key rotation fix applied")


def verify(path):
    with open(path, "rb") as f:
        data = f.read()
    for run in RUNS:
        stock = data.count(struct.pack(f"<{len(run)}I", *(p[1] for p in run)))
        fixed = data.count(struct.pack(f"<{len(run)}I", *(p[2] for p in run)))
        if fixed != 1:
            sys.exit(f"{path}: fix missing (fixed={fixed}, stock={stock})")
    print(f"{path}: group key rotation fix present")


if __name__ == "__main__":
    actions = {"apply": apply, "verify": verify}
    if len(sys.argv) != 3 or sys.argv[1] not in actions:
        sys.exit(__doc__)
    actions[sys.argv[1]](sys.argv[2])
