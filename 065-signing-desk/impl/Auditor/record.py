# The auditor is the only writer of AuditEntry. Each row chains the previous
# row's hash, so deleting or editing a middle row makes GET /v1/audit report
# valid: false instead of silently losing history.
#
# The Python body cannot import hashlib (the build splices it into main.py),
# so SHA-256 is written out here. It is the standard algorithm, checked against
# hashlib during development; smoke.sh proves the chain end to end.
_K = [
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
]


def _rotr(value, bits):
    return ((value >> bits) | (value << (32 - bits))) & 0xFFFFFFFF


def _sha256_hex(text):
    data = text.encode("utf-8")
    state = [0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
             0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19]
    bit_length = len(data) * 8
    data += b"\x80"
    while len(data) % 64 != 56:
        data += b"\x00"
    data += bit_length.to_bytes(8, "big")

    for offset in range(0, len(data), 64):
        words = [int.from_bytes(data[offset + i:offset + i + 4], "big") for i in range(0, 64, 4)]
        for i in range(16, 64):
            s0 = _rotr(words[i - 15], 7) ^ _rotr(words[i - 15], 18) ^ (words[i - 15] >> 3)
            s1 = _rotr(words[i - 2], 17) ^ _rotr(words[i - 2], 19) ^ (words[i - 2] >> 10)
            words.append((words[i - 16] + s0 + words[i - 7] + s1) & 0xFFFFFFFF)

        a, b, c, d, e, f, g, h = state
        for i in range(64):
            big_s1 = _rotr(e, 6) ^ _rotr(e, 11) ^ _rotr(e, 25)
            choose = (e & f) ^ ((~e & 0xFFFFFFFF) & g)
            temp1 = (h + big_s1 + choose + _K[i] + words[i]) & 0xFFFFFFFF
            big_s0 = _rotr(a, 2) ^ _rotr(a, 13) ^ _rotr(a, 22)
            majority = (a & b) ^ (a & c) ^ (b & c)
            temp2 = (big_s0 + majority) & 0xFFFFFFFF
            h, g, f, e, d, c, b, a = g, f, e, (d + temp1) & 0xFFFFFFFF, c, b, a, (temp1 + temp2) & 0xFFFFFFFF
        state = [(x + y) & 0xFFFFFFFF for x, y in zip(state, [a, b, c, d, e, f, g, h])]
    return "".join("%08x" % value for value in state)


def _link(prev, action, actor, detail):
    return _sha256_hex(prev + "|" + action + "|" + actor + "|" + detail)


def _prefix(envelope_id):
    return "audit:" + envelope_id + ":"


def _items(io, envelope_id):
    prefix = _prefix(envelope_id)
    found = []
    for item in io.scan():
        ident = str(item.get("id") or "")
        if not ident.startswith(prefix):
            continue
        row = item.get("b")
        if isinstance(row, dict):
            found.append((ident, row))
    found.sort(key=lambda pair: pair[0])
    return found


def record(input, io):
    entry_id = str(input.get("entryId") or "").strip()
    envelope_id = str(input.get("envelopeId") or "").strip()
    action = str(input.get("action") or "").strip()
    actor = str(input.get("actor") or "").strip()
    detail = str(input.get("detail") or "")
    if not entry_id or not envelope_id or not action:
        return {"skipped": True}

    items = _items(io, envelope_id)
    for _, row in items:
        if row.get("id") == entry_id:
            return {"skipped": True}

    if items:
        last = items[-1][1]
        seq = int(last.get("seq") or len(items)) + 1
        prev = str(last.get("hash") or "genesis")
    else:
        seq = 1
        prev = "genesis"

    digest = _link(prev, action, actor, detail)
    key = _prefix(envelope_id) + ("%06d" % seq)
    io.set(key, {
        "id": entry_id,
        "envelopeId": envelope_id,
        "seq": seq,
        "action": action,
        "actor": actor,
        "detail": detail,
        "prevHash": prev,
        "hash": digest,
        "createdAt": now(),
    })
    return {"ok": True, "seq": seq, "hash": digest}
