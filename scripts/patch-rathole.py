#!/usr/bin/env python3
"""Auditable downstream build-only hardening for rathole 0.5.0.
Remove obsolete build tooling and increase UDP receive buffers without changing the wire protocol.
"""
from pathlib import Path
import sys,re
root=Path(sys.argv[1]);manifest=root/'Cargo.toml';text=manifest.read_text()
text=re.sub(r'\[dependencies\.atty\]\n.*?(?=\n\[)', '',text,flags=re.S)
text=re.sub(r'\[build-dependencies\.vergen\]\n.*?(?=\n\[)', '',text,flags=re.S)
for dependency in ['console-subscriber','tokio-native-tls','tokio-tungstenite','tokio-util','futures-core','futures-sink']:
    text=re.sub(r'\[dependencies\.'+re.escape(dependency)+r'\]\n.*?(?=\n\[)', '',text,flags=re.S)
text=text.replace('[dependencies.clap]\n','[dependencies.clap]\ndefault-features = false\n')
# clap's color feature pulls the unsafe atty implementation. Plain help output needs only std + derive.
text=re.sub(r'(\[dependencies.clap\].*?features = )\[[^]]*\]',r'\1["derive", "std"]',text,flags=re.S)
features='''[features]
default = ["server", "client", "noise", "hot-reload"]
embedded = ["server", "client", "noise", "hot-reload"]
server = []
client = []
noise = ["snowstorm", "base64"]
hot-reload = ["notify"]

'''
text=re.sub(r'\[features\].*?(?=\[workspace\]|\Z)',features,text,flags=re.S)
text=text.replace("default-features = false\ndefault-features = false", "default-features = false")
manifest.write_text(text)
main=root/'src/main.rs';text=main.read_text().replace('atty::is(atty::Stream::Stdout)','std::io::IsTerminal::is_terminal(&std::io::stdout())');main.write_text(text)
(root/'build.rs').write_text(r'''fn main() {
    println!("cargo:rustc-check-cfg=cfg(feature, values(\"console\", \"tls\", \"websocket\"))");
    for (key,value) in [
        ("VERGEN_BUILD_SEMVER", "0.5.0-holepunch.2".to_string()),
        ("VERGEN_BUILD_TIMESTAMP", "reproducible".to_string()),
        ("VERGEN_CARGO_TARGET_TRIPLE", std::env::var("TARGET").unwrap()),
        ("VERGEN_CARGO_PROFILE", std::env::var("PROFILE").unwrap()),
        ("VERGEN_CARGO_FEATURES", "server,client,noise,hot-reload".to_string()),
    ] { println!("cargo:rustc-env={key}={value}"); }
}
''')

# The wire protocol already carries u16 lengths; the upstream 2 KiB receive buffer
# silently truncated larger datagrams before they reached the shared gateway.
constants=root/'src/constants.rs'
text=constants.read_text()
assert 'pub const UDP_BUFFER_SIZE: usize = 2048;' in text or 'pub const UDP_BUFFER_SIZE: usize = 65507;' in text
constants.write_text(text.replace('pub const UDP_BUFFER_SIZE: usize = 2048;', 'pub const UDP_BUFFER_SIZE: usize = 65507;'))

# snowstorm requires snow 0.9. Pin its source and change only the dalek
# requirement so the Noise implementation uses the fixed 5.1 release.
import hashlib
import tarfile
import urllib.request

archive = root / "snow-0.9.7.crate"
urllib.request.urlretrieve("https://static.crates.io/crates/snow/snow-0.9.7.crate", archive)
if hashlib.sha256(archive.read_bytes()).hexdigest() != "5009f31bf053078fec5741f014e5ab0dfc17fb474a105a7bc3ff3a41b1481444":
    raise ValueError("snow source SHA-256 mismatch")
with tarfile.open(archive) as source:
    # Debian bookworm's Python may predate tarfile extraction filters.
    # Copy only regular crate files, without restoring links or permissions.
    for member in source:
        relative = Path(member.name)
        if (not member.isfile() or not relative.parts or relative.parts[0] != "snow-0.9.7"
                or ".." in relative.parts or "\\" in member.name or ":" in member.name):
            raise ValueError("unexpected snow archive entry")
        destination = root / relative
        destination.parent.mkdir(parents=True, exist_ok=True)
        with source.extractfile(member) as stream, destination.open("xb") as target:
            target.write(stream.read())
archive.unlink()
snow = root / "snow-0.9.7" / "Cargo.toml"
old = '[dependencies.curve25519-dalek]\nversion = "4"'
content = snow.read_text(encoding="utf-8")
if content.count(old) != 1:
    raise ValueError("unexpected snow dependency declaration")
snow.write_text(content.replace(old, old.replace('"4"', '"5.1"')), encoding="utf-8")
with manifest.open("a", encoding="utf-8") as output:
    output.write('\n[patch.crates-io]\nsnow = { path = "snow-0.9.7" }\n')
