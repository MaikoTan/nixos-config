"""把闭源二进制里硬编码的 Debian 路径改写成 NixOS 运行时路径。

二进制来自官方 deb，无法重新编译，只能在字符串表里原地替换：
新字符串必须不短于原字符串，且只替换「后面紧跟 NUL」的独立字符串，
其余字节补 NUL，避免破坏同一段里更长的路径（如 .../res/custom.json）。
"""

import sys

# 注意：custom.json 在 /usr/share/pgyvpn/res 之后，是独立字符串；
# 先替换它再替换前缀，也不会互相干扰（独立字符串检测要求末尾是 NUL）。
REPLACEMENTS = [
    (b"/usr/share/pgyvpn/res/custom.json", b"/run/pgyvpn/res/custom.json"),
    (b"/usr/share/pgyvpn/res", b"/run/pgyvpn/res"),
    (b"/usr/sbin/pgystarnet", b"/run/pgy/starnet"),
]

# 每个文件至少要命中这些替换，上游改路径时能在构建期直接暴露。
EXPECTED = {
    "pgyvisitor": [b"/usr/share/pgyvpn/res", b"/usr/share/pgyvpn/res/custom.json"],
    "pgyvpn_svr": [b"/usr/share/pgyvpn/res/custom.json", b"/usr/sbin/pgystarnet"],
}


def replace_standalone(
    path: str, data: bytes, old: bytes, new: bytes
) -> tuple[bytes, int]:
    assert len(new) <= len(old), f"replacement too long: {old!r} -> {new!r}"
    hits = 0
    pos = 0
    while True:
        pos = data.find(old, pos)
        if pos < 0:
            break
        end = pos + len(old)
        if end < len(data) and data[end : end + 1] == b"\x00":
            data = data[:pos] + new + b"\x00" * (len(old) - len(new)) + data[end:]
            hits += 1
        pos = end
    return data, hits


def main() -> int:
    if len(sys.argv) < 2:
        print("usage: patch-strings.py <binary>...", file=sys.stderr)
        return 2

    for path in sys.argv[1:]:
        name = path.rsplit("/", 1)[-1]
        with open(path, "rb") as fh:
            data = fh.read()

        hits = {}
        for old, new in REPLACEMENTS:
            data, hits[old] = replace_standalone(path, data, old, new)

        for needle in EXPECTED.get(name, []):
            if hits.get(needle, 0) == 0:
                print(
                    f"{path}: expected pattern not found: {needle!r}", file=sys.stderr
                )
                return 1

        with open(path, "wb") as fh:
            fh.write(data)
        print(f"{path}: path strings patched")

    return 0


if __name__ == "__main__":
    sys.exit(main())
