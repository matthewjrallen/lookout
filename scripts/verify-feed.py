"""Verify the signed feed's public metadata and each referenced archive and note."""
import argparse
import base64
import hashlib
import pathlib
import re
import subprocess
import tempfile
import urllib.parse
import xml.etree.ElementTree as ET

SPARKLE = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
BASE = "https://matthewjrallen.github.io/lookout/"
RELEASES = "https://github.com/matthewjrallen/lookout/releases/download/"
KEY_NAME = "lookout-ed25519.pub"
SIGNATURE_VERIFIER = pathlib.Path(__file__).with_name("verify-signature.swift")


def require(condition, message):
    if not condition:
        raise SystemExit(message)


def download(url, destination):
    subprocess.run(
        ["curl", "--fail", "--silent", "--show-error", "--location", "--retry", "5",
         "--retry-all-errors", "--max-time", "120", "--proto", "=https", "--proto-redir", "=https",
         "--output", str(destination), url], check=True,
    )


def check_signature(path, key, signature, length):
    require(path.stat().st_size == int(length), f"Incorrect length for {path.name}")
    require(len(base64.b64decode(signature, validate=True)) == 64, f"Malformed signature for {path.name}")
    subprocess.run(["swift", str(SIGNATURE_VERIFIER), key, signature, str(path)], check=True)


def verify(site, key, version, expected_build, expected_channel, archive, public):
    feed = site / "appcast.xml"
    contents = feed.read_bytes()
    require((site / KEY_NAME).read_text().strip() == key, "Site verification key does not match Info.plist")
    channel = ET.fromstring(contents).find("channel")
    require(channel is not None, "Missing RSS channel")
    items = channel.findall("item")
    versions = set()
    marketing_versions = set()
    target = None

    with tempfile.TemporaryDirectory(prefix="lookout-verify-") as temporary:
        temp = pathlib.Path(temporary)
        # Sparkle 2.10 appends its signature and the signed byte length in a trailing XML comment.
        footer = re.search(rb"<!-- sparkle-signatures:\s+edSignature: ([A-Za-z0-9+/=]+)\s+length: ([0-9]+)\s+-->\s*$", contents)
        require(footer is not None, "Feed signature is missing")
        body = temp / "signed-feed-payload"
        body.write_bytes(contents[:footer.start()])
        check_signature(body, key, footer[1].decode("ascii"), footer[2].decode("ascii"))
        if public:
            for name in ("appcast.xml", KEY_NAME):
                download(BASE + name, temp / name)
                require((temp / name).read_bytes() == (site / name).read_bytes(), f"Unexpected hosted {name}")

        for item in items:
            item_build = int(item.findtext(SPARKLE + "version"))
            item_version = item.findtext(SPARKLE + "shortVersionString")
            require(item_build > 0 and item_build not in versions, "Duplicate or invalid build number")
            require(item_version not in marketing_versions, "Duplicate version")
            versions.add(item_build)
            marketing_versions.add(item_version)
            item_channel = item.findtext(SPARKLE + "channel")
            require(item_channel in ("stable", "prerelease"), "Invalid Sparkle channel")
            enclosure = item.find("enclosure")
            require(enclosure is not None, "Missing enclosure")
            name = f"Lookout-{item_version}.dmg"
            url = RELEASES + f"v{item_version}/{name}"
            require(enclosure.get("url") == url, f"Unexpected archive URL for {item_version}")
            notes = item.find(SPARKLE + "releaseNotesLink")
            notes_name = f"Lookout-{item_version}.html"
            require(notes is not None and notes.text.strip() == BASE + notes_name, "Unexpected notes URL")
            check_signature(site / notes_name, key, notes.get(SPARKLE + "edSignature"), notes.get(SPARKLE + "length"))

            per_release_sums = f"Lookout-{item_version}-SHA256SUMS.txt"
            digest, checksum_filename = (site / per_release_sums).read_text().strip().split()
            require(checksum_filename == name and len(bytes.fromhex(digest)) == 32, "Invalid SHA256SUMS.txt")

            if item_version == version:
                target = item_build
                require(item_build == expected_build and item_channel == expected_channel,
                        "Appcast entry does not match expected build or channel")
                if archive is not None:
                    check_signature(archive, key, enclosure.get(SPARKLE + "edSignature"), enclosure.get("length"))
                    require(hashlib.sha256(archive.read_bytes()).hexdigest() == digest, "Local DMG checksum mismatch")
            if public:
                for hosted in (notes_name, per_release_sums):
                    download(BASE + urllib.parse.quote(hosted), temp / hosted)
                    require((temp / hosted).read_bytes() == (site / hosted).read_bytes(), f"Hosted {hosted} does not match")
                destination = temp / name
                download(url, destination)
                check_signature(destination, key, enclosure.get(SPARKLE + "edSignature"), enclosure.get("length"))
                require(hashlib.sha256(destination.read_bytes()).hexdigest() == digest, f"Incorrect SHA-256 for {name}")
                download(RELEASES + f"v{item_version}/SHA256SUMS.txt", temp / "SHA256SUMS.txt")
                require((temp / "SHA256SUMS.txt").read_bytes() == (site / per_release_sums).read_bytes(),
                        "Release checksum asset does not match the Pages copy")
            require(item.find(SPARKLE + "deltas") is None, "Unexpected delta references")

    require(target is not None and target == max(versions), "Target is missing or its build is older than a prior release")
    print(f"Verified {len(versions)} appcast item(s).")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--site", type=pathlib.Path, required=True)
    parser.add_argument("--key", required=True)
    parser.add_argument("--version", required=True)
    parser.add_argument("--build", dest="expected_build", type=int, required=True)
    parser.add_argument("--channel", dest="expected_channel", required=True)
    parser.add_argument("--archive", type=pathlib.Path)
    parser.add_argument("--public", action="store_true")
    verify(**vars(parser.parse_args()))
