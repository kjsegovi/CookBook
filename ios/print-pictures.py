"""Prints small copies of the test pictures as text, for reading them from a job's log: python3 ios/print-pictures.py ios/build/screens"""
import base64, json, pathlib, subprocess, sys

folder = pathlib.Path(sys.argv[1])
for test in json.loads((folder / "manifest.json").read_text()):
    for picture in test["attachments"]:
        name = picture["suggestedHumanReadableName"]
        if not name[:2].isdigit() and not name[:2] in ("1 ", "2 "): continue
        subprocess.run(["sips", "-Z", "1000", "-s", "format", "jpeg", "-s", "formatOptions", "50", folder / picture["exportedFileName"], "--out", "/tmp/small.jpg"], check=True, capture_output=True)
        text = base64.b64encode(pathlib.Path("/tmp/small.jpg").read_bytes()).decode()
        print(f"PICTURE {folder.name}/{name}")
        for start in range(0, len(text), 8000): print("DATA " + text[start:start + 8000])
        print("END")
