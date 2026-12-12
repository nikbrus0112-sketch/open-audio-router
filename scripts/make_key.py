"""Generates the manifest "key" that gives the unpacked extension the same ID on every
machine and folder (Chrome derives the ID from this public key), and prints the ID.

    python3 scripts/make_key.py [--private-out PATH]   # writes manifest.json's "key"
    python3 scripts/make_key.py --id                  # prints the ID for the current key

The private key isn't needed for unpacked installs and is kept out of the repo
(written only if --private-out is given)."""
import base64, hashlib, json, subprocess, sys, pathlib
ROOT = pathlib.Path(__file__).resolve().parent.parent
MANIFEST = ROOT / "manifest.json"

def ext_id(key_b64):
    digest = hashlib.sha256(base64.b64decode(key_b64)).hexdigest()[:32]
    return "".join(chr(ord("a") + int(c, 16)) for c in digest)

if __name__ == "__main__":
    m = json.loads(MANIFEST.read_text())
    if "--id" in sys.argv:
        print(ext_id(m["key"])); sys.exit(0)
    pem = subprocess.run(["openssl", "genrsa", "2048"], capture_output=True, check=True).stdout
    der = subprocess.run(["openssl", "rsa", "-pubout", "-outform", "DER"], input=pem, capture_output=True, check=True).stdout
    if "--private-out" in sys.argv:
        out = pathlib.Path(sys.argv[sys.argv.index("--private-out") + 1]).expanduser()
        out.write_bytes(pem); out.chmod(0o600)
    key = base64.b64encode(der).decode()
    text = MANIFEST.read_text()
    m["key"] = key
    # Keep the file's layout: insert/replace just the key line after "version".
    lines = [l for l in text.splitlines() if not l.strip().startswith('"key"')]
    i = next(n for n, l in enumerate(lines) if l.strip().startswith('"version"'))
    lines.insert(i + 1, f'  "key": "{key}",')
    MANIFEST.write_text("\n".join(lines) + "\n")
    json.loads(MANIFEST.read_text())
    print(ext_id(key))
