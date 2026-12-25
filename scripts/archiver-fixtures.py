"""Makes the fixtures of scripts/archiver-tests.sh. Usage: python3 -I fixtures.py <folder> <7zz>"""
import os, subprocess, sys, tarfile, zipfile, io

d, sz = sys.argv[1], sys.argv[2]
os.makedirs(d + "/outside", exist_ok=True)
open(d + "/outside/secret.txt", "w").write("do not read\n")
src = d + "/src"
os.makedirs(src + "/docs", exist_ok=True)
open(src + "/docs/hello.txt", "w").write("hello\n")

def seven(args):
    subprocess.run([sz] + args, check=True, stdout=subprocess.DEVNULL, cwd=src)

seven(["a", "-tzip", "../plain.zip", "docs"])
seven(["a", "-t7z", "../plain.7z", "docs"])
open(src + "/docs/pad.bin", "wb").write(os.urandom(5000))
seven(["a", "-t7z", "-v1k", "../split.7z", "docs"])  # split.7z.001, .002 ...
seven(["a", "-tzip", "-ppw", "-mem=AES256", "../secret.zip", "docs"])
with tarfile.open(d + "/plain.tar.gz", "w:gz") as t:
    t.add(src + "/docs", arcname="docs")

# Hostile: ../ and absolute names, a link out of the folder and a file written through it.
out = d + "/outside"
def hostile_zip():
    with zipfile.ZipFile(d + "/evil.zip", "w") as z:
        z.writestr("docs/hello.txt", "hello\n")
        z.writestr("../escape.txt", "x")
        z.writestr("../../escape.txt", "x")
        z.writestr("/abs-escape.txt", "x")
        info = zipfile.ZipInfo("link"); info.create_system = 3; info.external_attr = (0o120777 << 16)
        z.writestr(info, out)
        z.writestr("link/pwned.txt", "x")
hostile_zip()
def hostile_tar():
    with tarfile.open(d + "/evil.tar", "w") as t:
        for name, data in [("../escape.txt", b"x"), ("/abs-escape.txt", b"x"), ("link/pwned.txt", b"x")]:
            if name == "link/pwned.txt":
                l = tarfile.TarInfo("link"); l.type = tarfile.SYMTYPE; l.linkname = out; t.addfile(l)
            i = tarfile.TarInfo(name); i.size = len(data); t.addfile(i, io.BytesIO(data))
        h = tarfile.TarInfo("hard"); h.type = tarfile.LNKTYPE; h.linkname = out + "/secret.txt"; t.addfile(h)
hostile_tar()
# A 7z of the evil zip contents is made by 7-Zip itself, so it carries the link as stored.
os.makedirs(d + "/evil-src", exist_ok=True)
try:
    os.symlink(out, d + "/evil-src/link")
    subprocess.run([sz, "a", "-t7z", "-snl", "../evil.7z", "link"], check=True, stdout=subprocess.DEVNULL, cwd=d + "/evil-src")
except Exception as e:
    print("note: evil.7z not made:", e)

# A tar under the name of a 7z, which 7-Zip opens all the same: a hard link out of the folder, and one within.
with tarfile.open(d + "/hardout.7z", "w") as t:
    h = tarfile.TarInfo("h"); h.type = tarfile.LNKTYPE; h.linkname = "../in/hardout.7z"; t.addfile(h)
with tarfile.open(d + "/hardin.7z", "w") as t:
    i = tarfile.TarInfo("a.txt"); i.size = 1; t.addfile(i, io.BytesIO(b"x"))
    h = tarfile.TarInfo("b.txt"); h.type = tarfile.LNKTYPE; h.linkname = "a.txt"; t.addfile(h)

# About 1.5 GB (stored, so it is I/O bound) that takes a while to unpack: for cancel and the killed service.
with open(src + "/random.bin", "wb") as f:
    for _ in range(1500):
        f.write(os.urandom(1 << 20))
seven(["a", "-t7z", "-mx=0", "../big.7z", "random.bin"])
os.remove(src + "/random.bin")
