"""Rebuild a Salesforce DX project from a recipe bundle (*-source.json) and verify its checksum.
Shared by RC-80 and RC-82. Accepts both bundle layouts:
  - files as a map  {"path": "content", ...}       (RC-80, "format": 1)
  - files as a list [{"path": ..., "content": ...}] (RC-82)
Usage: python3 -I unpack.py <bundle.json> [target_dir]   (default target: ./unpacked)"""
import hashlib, json, os, sys

def entries(bundle):
    files = bundle["files"]
    if isinstance(files, dict):
        return "map", sorted(files.items())
    if isinstance(files, list):
        return "list", sorted(((f["path"], f["content"]) for f in files), key=lambda x: x[0])
    sys.exit("Unsupported bundle layout")

def main():
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    bundle = json.load(open(sys.argv[1], encoding="utf-8"))
    target = sys.argv[2] if len(sys.argv) > 2 else "unpacked"
    layout, items = entries(bundle)
    digest = hashlib.sha256()
    for rel, content in items:
        if rel.startswith(("/", "..")) or "/../" in rel or "\\" in rel:
            sys.exit(f"Unsafe path in bundle: {rel}")
        path = os.path.join(target, rel)
        os.makedirs(os.path.dirname(path) or ".", exist_ok=True)
        with open(path, "w", encoding="utf-8", newline="") as fh:
            fh.write(content)
        if layout == "map":
            digest.update(rel.encode() + b"\0" + content.encode("utf-8") + b"\0")
        else:
            digest.update(rel.encode()); digest.update(content.encode("utf-8"))
    print(f"Wrote {len(items)} files to {target}")
    expected = bundle.get("sha256")
    if expected and expected != digest.hexdigest():
        sys.exit("CHECKSUM MISMATCH: the bundle may be corrupted")
    print("Checksum OK" if expected else f"SHA-256: {digest.hexdigest()} (no checksum in bundle)")

if __name__ == "__main__":
    main()
