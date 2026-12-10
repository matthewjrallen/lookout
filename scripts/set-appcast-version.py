"""Set the public version of one generated Sparkle item, ready for re-signing."""
import pathlib
import sys
from xml.dom import Node, minidom

SPARKLE = "http://www.andymatuschak.org/xml-namespaces/sparkle"

path, build, version = sys.argv[1:]
path = pathlib.Path(path)
document = minidom.parse(str(path))
items = document.getElementsByTagName("item")
matches = [
    item for item in items
    if item.getElementsByTagNameNS(SPARKLE, "version")[0].firstChild.data == build
]
if len(matches) != 1:
    raise SystemExit("Expected exactly one Sparkle item for this build")

item = matches[0]
item.getElementsByTagName("title")[0].firstChild.data = version
item.getElementsByTagNameNS(SPARKLE, "shortVersionString")[0].firstChild.data = version

for node in list(document.childNodes):
    if node.nodeType == Node.COMMENT_NODE and node.data.startswith(" sparkle-signatures:"):
        document.removeChild(node)
path.write_bytes(document.toxml(encoding="utf-8"))
