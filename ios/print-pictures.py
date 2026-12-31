"""Prints small copies of the test pictures as text, for reading them from a job's log: python3 ios/print-pictures.py ios/build/screens"""
import base64, json, pathlib, subprocess, sys

folder = pathlib.Path(sys.argv[1])
manifest = folder / "manifest.json"
if manifest.exists():
    pictures = [(picture["suggestedHumanReadableName"], folder / picture["exportedFileName"]) for test in json.loads(manifest.read_text()) for picture in test["attachments"]]
    pictures = [(name, file) for name, file in pictures if name[:1].isdigit()]
else: pictures = [(file.name, file) for file in sorted(folder.glob("*.png"))]
for name, file in pictures:
    subprocess.run(["sips", "-Z", "1000", "-s", "format", "jpeg", "-s", "formatOptions", "50", file, "--out", "/tmp/small.jpg"], check=True, capture_output=True)
    text = base64.b64encode(pathlib.Path("/tmp/small.jpg").read_bytes()).decode()
    print(f"PICTURE {folder.name}/{name}")
    for start in range(0, len(text), 8000): print("DATA " + text[start:start + 8000])
    print("END")
