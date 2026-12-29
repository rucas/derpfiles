"""Replace sideways scans in Papra with an upright copy it can read.

Works on the documents papra_scan_rename tagged needs-ocr. Every page is read at
all four angles and turned to the one with the most real words. Papra reads the
image inside a PDF page and ignores the page's rotation flag, so the image itself
is turned.

Papra cannot swap a document's file, so the upright copy is uploaded as a new
document. Once Papra has read it, it gets the old one's name, tags, date and
notes, and the old one goes to Papra's trash. If anything fails before that, the
copy is trashed instead and the old document stays as it was.

A document that turning does not make readable is left alone, still tagged.

The last stdout line is a JSON summary, which Windmill keeps as the job result.
"""

import argparse
import concurrent.futures
import json
import os
import pathlib
import re
import subprocess
import sys
import tempfile
import time
import urllib.request
import uuid

import img2pdf
from papra_scan_rename import OCR_TAG, http_json, is_readable, list_documents, read_secret
from PIL import Image

PERMISSIONS = {
    "documents:create",
    "documents:delete",
    "documents:read",
    "documents:update",
    "tags:read",
}
# Clockwise turns. Pillow names them counterclockwise
TURNS = {
    0: None,
    90: Image.Transpose.ROTATE_270,
    180: Image.Transpose.ROTATE_180,
    270: Image.Transpose.ROTATE_90,
}
# How many times more real words a turn must give. Measured on this archive,
# sideways pages gain 3.9 at least, and noise on an upright ID card up to 2.3.
# shortcut: an upside-down page gains about 2, so it is not turned. Such pages
# read well enough to rarely be tagged, revisit if they start to show up
MIN_GAIN = 3
EXTRACTION_TIMEOUT = 600


class NotFixable(Exception):
    """The document is not a sideways scan, so it is left alone."""


def run(*command):
    return subprocess.run(command, check=True, capture_output=True, text=True).stdout


def real_words(text):
    return sum(bool(re.fullmatch(r"[A-Za-z]{4,}[.,:;)]?", t)) for t in text.split())


def best_turn(words):
    """The turn with the most real words, or 0 if none clearly beats upright."""
    turn = max(words, key=words.get)
    return turn if words[turn] >= MIN_GAIN * max(words[0], 1) else 0


def page_images(pdf, folder):
    """The scanned image of every page, with its resolution."""
    pages = int(re.search(r"^Pages:\s+(\d+)", run("pdfinfo", pdf), re.M)[1])
    rows = [line.split() for line in run("pdfimages", "-list", pdf).splitlines()[2:]]
    if [int(row[0]) for row in rows] != list(range(1, pages + 1)):
        raise NotFixable("not a plain scan of one image per page")
    run("pdfimages", "-png", pdf, folder / "page")
    return [(p, int(r[12])) for p, r in zip(sorted(folder.glob("page-*.png")), rows)]


def turned_page(path, resolution, turn):
    """The page image turned and saved ready for the PDF, and the text on it."""
    with Image.open(path) as image:
        turned = image.transpose(TURNS[turn]) if turn else image
        if image.mode == "1":
            out, options = path.with_suffix(f".{turn}.tiff"), {"compression": "group4"}
        else:
            out, options = path.with_suffix(f".{turn}.jpg"), {"quality": 95}
        turned.save(out, dpi=(resolution, resolution), **options)
    # Mode 6 is what Papra reads with. The default half reads sideways text, which
    # hides how much a turn helps
    return out, run("tesseract", out, "stdout", "-l", "eng", "--psm", "6")


def upright_pdf(pdf, folder):
    """Write an upright copy of the PDF. Returns its path and the turns made."""
    files, texts, turns = [], [], []
    with concurrent.futures.ThreadPoolExecutor(4) as pool:
        for path, resolution in page_images(pdf, folder):
            tries = pool.map(lambda turn: turned_page(path, resolution, turn), TURNS)
            tries = dict(zip(TURNS, tries))
            turn = best_turn({t: real_words(text) for t, (_, text) in tries.items()})
            file, text = tries[turn]
            files.append(str(file))
            texts.append(text)
            turns.append(turn)
    if not any(turns):
        raise NotFixable("no page reads better when turned")
    if not is_readable("\n".join(texts)):
        raise NotFixable("still unreadable when turned")
    upright = folder / "upright.pdf"
    upright.write_bytes(img2pdf.convert(files))
    return upright, turns


def download(url, token, path):
    req = urllib.request.Request(url, headers={"Authorization": f"Bearer {token}"})
    with urllib.request.urlopen(req, timeout=60) as resp:
        path.write_bytes(resp.read())


def upload(docs_url, token, filename, data):
    boundary = uuid.uuid4().hex
    filename = re.sub(r'["\r\n]', "_", filename)
    head = (
        f"--{boundary}\r\n"
        f'Content-Disposition: form-data; name="file"; filename="{filename}"\r\n'
        "Content-Type: application/pdf\r\n\r\n"
    )
    req = urllib.request.Request(
        docs_url,
        data=head.encode() + data + f"\r\n--{boundary}--\r\n".encode(),
        headers={
            "Authorization": f"Bearer {token}",
            "Content-Type": f"multipart/form-data; boundary={boundary}",
        },
    )
    with urllib.request.urlopen(req, timeout=60) as resp:
        return json.load(resp)["document"]["id"]


def wait_for_text(url, token):
    deadline = time.monotonic() + EXTRACTION_TIMEOUT
    while time.monotonic() < deadline:
        document = http_json(url, token=token)["document"]
        if (document["content"] or "").strip():
            return document
        time.sleep(5)
    raise TimeoutError("Papra did not read the upright copy in time")


def copy_details(old, new, url, token):
    details = {k: old[k] for k in ("name", "documentDate", "notes") if old.get(k)}
    http_json(url, details, token, method="PATCH")
    present = {t["id"] for t in new["tags"]}
    for tag in old["tags"]:
        if tag["name"] != OCR_TAG["name"] and tag["id"] not in present:
            http_json(f"{url}/tags", {"tagId": tag["id"]}, token)


def replace(old, upright, docs_url, token):
    copy_url = f"{docs_url}/{upload(docs_url, token, old['originalName'], upright.read_bytes())}"
    try:
        new = wait_for_text(copy_url, token)
        if not is_readable(new["content"]):
            raise ValueError("Papra could not read the upright copy")
        copy_details(old, new, copy_url, token)
    except Exception:
        http_json(copy_url, token=token, method="DELETE")
        raise
    # Outside the try, so an unclear failure here never trashes both
    http_json(f"{docs_url}/{old['id']}", token=token, method="DELETE")


def self_check():
    assert best_turn({0: 18, 90: 80, 180: 9, 270: 49}) == 90
    assert best_turn({0: 7, 90: 99, 180: 11, 270: 151}) == 270
    assert best_turn({0: 0, 90: 3, 180: 1, 270: 1}) == 90
    assert best_turn({0: 14, 90: 32, 180: 15, 270: 30}) == 0
    assert best_turn({0: 0, 90: 0, 180: 0, 270: 0}) == 0
    assert real_words("Thank you for your purchase") == 3
    assert real_words("|8 EE Qo « / A & £9 S593 wld Yo ed O") == 0


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--papra-url", required=True)
    p.add_argument("--papra-token-file", required=True)
    p.add_argument("--organization", required=True, help="Papra organization id")
    p.add_argument("--dry-run", action="store_true")
    args = p.parse_args()

    self_check()
    # One thread per page read, since four run at once
    os.environ["OMP_THREAD_LIMIT"] = "1"

    token = read_secret(args.papra_token_file)
    api_url = f"{args.papra_url.rstrip('/')}/api"
    docs_url = f"{api_url}/organizations/{args.organization}/documents"

    # Without delete, every run would leave another copy behind
    key = http_json(f"{api_url}/api-keys/current", token=token)["apiKey"]
    missing = PERMISSIONS - set(key["permissions"])
    if missing:
        sys.exit(f"The Papra token lacks: {', '.join(sorted(missing))}")

    fixed, left_alone, errors = [], [], []

    def report(bucket, line):
        bucket.append(line)
        print(line, file=sys.stderr, flush=True)

    for listed in list_documents(docs_url, token):
        if OCR_TAG["name"] not in {t["name"] for t in listed["tags"]}:
            continue
        name, url = listed["name"], f"{docs_url}/{listed['id']}"
        try:
            old = http_json(url, token=token)["document"]
            if old["mimeType"] != "application/pdf":
                raise NotFixable("not a PDF")
            if any(prop["value"] for prop in old["customProperties"]):
                raise NotFixable("has custom properties, which would be lost")
            with tempfile.TemporaryDirectory() as folder:
                folder = pathlib.Path(folder)
                download(f"{url}/file", token, folder / "scan.pdf")
                upright, turns = upright_pdf(folder / "scan.pdf", folder)
                if not args.dry_run:
                    replace(old, upright, docs_url, token)
            report(fixed, f"{name}: pages turned {', '.join(map(str, turns))}")
        except NotFixable as reason:
            report(left_alone, f"{name}: {reason}")
        except (OSError, ValueError, KeyError, subprocess.CalledProcessError) as err:
            report(errors, f"{name}: {err!r}")

    print(
        json.dumps(
            {
                "dry_run": args.dry_run,
                "fixed": fixed,
                "left_alone": left_alone,
                "errors": errors,
            }
        )
    )
    sys.exit(1 if errors else 0)


if __name__ == "__main__":
    main()
