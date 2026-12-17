import json
import urllib.request

req = urllib.request.Request(
    "https://api.github.com/repos/limine-bootloader/limine/releases/latest",
    headers={"User-Agent": "velo-kernel-build"},
)
rel = json.load(urllib.request.urlopen(req, timeout=60))
print("tag:", rel["tag_name"])
url = None
for asset in rel["assets"]:
    if asset["name"].endswith("binary.tar.gz"):
        url = asset["browser_download_url"]
        break
assert url, "no binary.tar.gz asset"
print("downloading:", url)
urllib.request.urlretrieve(url, "build/limine.tar.gz")
print("saved build/limine.tar.gz")
