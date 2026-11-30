"""Fetch pinned, IDFA-free official SDKs. Never download vendor code into Git history."""
import hashlib
import shutil
import urllib.request
import zipfile
from pathlib import Path

root = Path(__file__).resolve().parent.parent / "Vendor" / "AMap"
root.mkdir(parents=True, exist_ok=True)
packages = [
    ("AMapNaviKit", "https://a.amap.com/lbs/static/zip/AMap_iOS_Navi_Lib_V11.3.300.zip", "819f734826cf8b37686cd594919fa7abf5ca7a457d86eb0a532b22253c90db97"),
    ("AMapSearchKit", "https://a.amap.com/lbs/static/zip/AMap_iOS_Search_Lib_V9.8.1.zip", "d11e0b418319c74abf5228611f678b58130eac791e267d6d6e3e7ec9f41b2007"),
    ("AMapFoundationKit", "https://a.amap.com/lbs/static/zip/AMap_iOS_Foundation_NO_IDFA_Lib_V1.9.5.zip", "6800a9d47225e3be49fcc2efec7f343acd529fa10a4a05945d04ca3638dd5835"),
]
for name, url, expected in packages:
    archive = root / (name + ".zip")
    if not archive.exists():
        with urllib.request.urlopen(url, timeout=120) as response, archive.open("wb") as output:
            shutil.copyfileobj(response, output)
    assert hashlib.sha256(archive.read_bytes()).hexdigest() == expected, f"SDK checksum mismatch: {name}"
    with zipfile.ZipFile(archive) as z:
        for member in z.infolist():
            target = (root / member.filename).resolve()
            assert target.is_relative_to(root.resolve()), "Unsafe SDK archive path"
        z.extractall(root)
    print(f"Verified {name}")
