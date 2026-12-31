"""Check language coverage and printf arguments in bundled strings."""
import json
from pathlib import Path
import re
import subprocess

def read(language, table):
    path = Path("Resources") / f"{language}.lproj" / f"{table}.strings"
    return json.loads(subprocess.check_output(["plutil", "-convert", "json", "-o", "-", str(path)]))

def formats(text):
    return re.findall(r"%(?:\.\d+)?[df@]", text)

for table in ("Localizable", "InfoPlist"):
    en, ru = (read(locale, table) for locale in ("en", "ru"))
    assert en.keys() == ru.keys(), en.keys() ^ ru.keys()
    for key in en:
        assert en[key] and ru[key] and formats(en[key]) == formats(ru[key]), key
keys = read("en", "Localizable")
for source in Path("Sources").glob("*.swift"):
    for key in re.findall(r'\btr\("([^"]+)"\)', source.read_text()):
        assert key.replace(r"\n", "\n") in keys, (source, key)
print("English and Russian strings verified")
