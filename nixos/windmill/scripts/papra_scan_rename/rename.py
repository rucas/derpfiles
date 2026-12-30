"""Give scanned documents in Papra a real name, chosen by a local Ollama model.

    {DATE}_{ISSUER}_{TYPE}_{PERSON}.pdf     2025_ACME_W2_ALEX.pdf
                                            2025-01-31_ACME_INVOICE_ALEX.pdf

DATE is a bare year for documents about a whole year (tax forms) and a full
date otherwise. PERSON is the dependent (pet or child) the document names, else
JOINT if it names two adults, else whichever of the organization's tags the
model picks. A tax or insurance document naming two adults is JOINT even with a
dependent on it. A part the document does not state is left out. A name another
document already has gets a number, as in ACME_NOTICE_2.pdf.

Only documents still carrying the name the scanner gave them are renamed, so a
renamed document, by this script or by hand, is never picked up again. Papra
keeps the scanner's name as the document's original name.

A scan whose text is missing or noise, usually because the page is sideways, is
tagged needs-ocr instead. Tagged scans are left alone until the tag is removed.

A scan that has a real name, from this script or by hand, loses its inbox tag.

The last stdout line is a JSON summary, which Windmill keeps as the job result.
"""

import argparse
import datetime
import json
import re
import sys
import unicodedata
import urllib.request

SCAN_NAME_RE = re.compile(
    r"^(Estimate_\d{8}_\d{6}_\d+|\d{4}-\d{2}-\d{2}_scan.*)\.pdf$", re.IGNORECASE
)
# The first page or two identify a document, and this fits Ollama's 8192 tokens
MAX_CONTENT_CHARS = 6000
MAX_PART_CHARS = 40
YEARLY_CATEGORIES = ("tax", "insurance")
# "Date of Birth: 9/1/1990", "DOB 1-Sep-1990", "4y (08/20/2022)"
BIRTH_DATE_RE = re.compile(
    r"(?:\b(?:d\W?[o0]\W?b|birth ?da(?:te|y)|date of birth|born)\b\W{0,5}"
    r"|\b\d{1,2} ?(?:y|yrs?|years?)(?: old)?\.? ?\()"
    r"(?P<date>\d{1,2}[/-]\d{1,2}[/-]\d{2,4}"
    r"|\d{1,2}[ -][a-z]{3,9}[ -]\d{4}"
    r"|[a-z]{3,9} \d{1,2},? \d{4})",
    re.IGNORECASE,
)
DATE_RE = re.compile(
    r"\b(?:\d{1,2}[/-]\d{1,2}[/-]\d{2,4}|\d{4}-\d{2}-\d{2}"
    r"|[a-z]{3,9}\.? \d{1,2}, ?\d{4}|\d{1,2}[ -][a-z]{3,9}[ -]\d{4})\b",
    re.IGNORECASE,
)
DATE_FORMATS = (
    "%m %d %Y",
    "%m %d %y",
    "%Y %m %d",
    "%B %d %Y",
    "%b %d %Y",
    "%d %B %Y",
    "%d %b %Y",
)

INBOX_TAG = "inbox"
OCR_TAG = {
    "name": "needs-ocr",
    "color": "#D65D0E",
    "description": "Set by a script on scans whose text is unreadable. Never choose this tag.",
}
# Share of the text that is in real words. Measured on this archive's scans,
# sideways pages reach 0.27 at most and readable ones start at 0.39.
MIN_READABLE = 0.3
# Papra extracts text after adding a document, so give it time before judging
EXTRACTION_GRACE = datetime.timedelta(hours=1)

SYSTEM_PROMPT = """You file scanned household documents. The text comes from OCR and may contain errors. Reply with a JSON object:

- "issuer": the company, agency or clinic that issued the document, as the 1 to 3 word name people call it by. Leave out legal suffixes, departments and descriptions of the business. On a W-2, 1095, 1098, 1099 or 5498 form it is the employer, bank or payer that filled the form in, not the IRS that publishes it. On a receipt it is the shop, usually named at the top, not the card reader. On a letter it is the organization, not the person who signed. Empty if unclear.
- "type": what kind of document it is, in 1 to 4 words, such as a form number, receipt, invoice, statement, notice, certificate or policy. Do not repeat the issuer, person or date. Empty if you cannot tell.
- "person": the household member or pet the document is about. Only pick a first name. Empty if none fits.
- "date": for a tax form or other document covering a whole year, that year as YYYY. Otherwise the date the document was issued, or of the purchase or visit, as YYYY-MM-DD. Never a birth date, due date or expiry date. Empty if none is given.
- "category": "tax" for tax forms and returns, "insurance" for documents from an insurer such as policies, claims and explanations of benefits, "other" for everything else, including medical, veterinary and government records.
"""


def read_secret(path):
    with open(path, encoding="utf-8") as f:
        return f.read().strip()


def http_json(url, body=None, token=None, method=None, timeout=30):
    headers = {"Content-Type": "application/json"}
    if token:
        headers["Authorization"] = f"Bearer {token}"
    data = None if body is None else json.dumps(body).encode()
    req = urllib.request.Request(url, data=data, headers=headers, method=method)
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return None if resp.status == 204 else json.load(resp)


def list_documents(docs_url, token):
    documents = []
    while True:
        page = http_json(
            f"{docs_url}?pageSize=100&pageIndex={len(documents) // 100}", token=token
        )
        documents += page["documents"]
        if len(page["documents"]) < 100:
            return documents


def is_readable(content):
    tokens = content.split()
    real = [t for t in tokens if re.fullmatch(r"[A-Za-z]{4,}[.,:;)]?", t)]
    return len("".join(real)) > MIN_READABLE * len("".join(tokens))


def ask_ollama(url, model, content, people):
    text = {"type": "string"}
    # An enum, so OCR misspellings and store clerks can't end up as the person
    properties = {
        "issuer": text,
        "type": text,
        "person": {"type": "string", "enum": ["", *people]},
        "date": text,
        "category": {"type": "string", "enum": ["tax", "insurance", "other"]},
    }
    reply = http_json(
        f"{url}/api/chat",
        {
            "model": model,
            "messages": [
                {"role": "system", "content": SYSTEM_PROMPT},
                {"role": "user", "content": content[:MAX_CONTENT_CHARS]},
            ],
            "stream": False,
            "think": False,
            "format": {
                "type": "object",
                "properties": properties,
                "required": list(properties),
            },
            "options": {"temperature": 0},
        },
        timeout=300,
    )
    return json.loads(reply["message"]["content"])


def words(value):
    ascii_value = unicodedata.normalize("NFKD", value).encode("ascii", "ignore").decode()
    return re.findall(r"[A-Z0-9]+", ascii_value.replace("'", "").upper())


def clean_part(value):
    part = "_".join(words(value))
    if len(part) > MAX_PART_CHARS:
        part = part[: MAX_PART_CHARS + 1].rpartition("_")[0]
    return part


def clean_issuer(value, content):
    """The issuer if any real word of it is in the document, else empty.

    A name that only follows a letter's sign-off is the person who signed it.
    """
    before_signature = words(re.split(r"\b(?:sincerely|regards),", content, flags=re.I)[0])
    found = {w for w in words(value) if len(w) > 2} & set(before_signature)
    # OCR can join words, as in "StateFarm"
    joined = "".join(words(value))
    if found or (len(joined) > 2 and joined in before_signature):
        return clean_part(value)
    return ""


def people_in(tags, content):
    """The tags that appear in the document as a capitalised word."""
    return [
        t
        for t in tags
        if re.search(rf"\b({re.escape(t.capitalize())}|{re.escape(t.upper())})\b", content)
    ]


def fixed_person(adults, dependents, category, content):
    """The person the household rules settle on, or None to let the model pick."""
    named = people_in(dependents, content)
    named_adults = people_in(adults, content)
    joint = len(named_adults) > 1
    # Tax and insurance documents list dependents without being about them
    if named and not (joint and category in YEARLY_CATEGORIES):
        return named[0]
    if joint:
        return "JOINT"
    return named_adults[0] if named_adults else None


def without_birth_dates(content):
    """The text without any date that it gives as a birth date or beside an age."""
    for match in BIRTH_DATE_RE.finditer(content):
        content = content.replace(match["date"], "")
    return content


def dates_in(content):
    """Every full date in the text, as YYYY-MM-DD."""
    found = set()
    for match in DATE_RE.findall(content):
        text = " ".join(re.findall(r"\w+", match))
        for date_format in DATE_FORMATS:
            try:
                parsed = datetime.datetime.strptime(text, date_format)
            except ValueError:
                continue
            found.add(parsed.date().isoformat())
            break
    return found


def clean_date(value, category, content):
    """The date if it is real, past and its year is in the document, else empty.

    A bare year only counts on tax and insurance documents. Elsewhere it tends to
    be a model year or a copyright notice.
    """
    value = value.strip()
    if not re.fullmatch(r"\d{4}(-\d{2}-\d{2})?", value):
        return ""
    if len(value) == 4 and category not in YEARLY_CATEGORIES:
        return ""
    if not re.search(rf"{value[:4]}|\d[/.-]\d{{1,2}}[/.-]{value[2:4]}\b", content):
        return ""
    try:
        date = datetime.date.fromisoformat(value if len(value) > 4 else f"{value}-01-01")
    except ValueError:
        return ""
    return value if date <= datetime.date.today() else ""


def build_name(fields, content):
    """The file name for the model's answer, or None if it says too little."""
    doc_type = clean_part(fields["type"])
    date = clean_date(fields["date"], fields["category"], content)
    dates = dates_in(content)
    if fields["date"].strip() and not date and len(dates) == 1:
        # The model misread a date, and there is only one it can have meant
        date = clean_date(dates.pop(), fields["category"], content)
    issuer = clean_issuer(fields["issuer"], content)
    person = clean_part(fields["person"])
    if not doc_type or not (issuer or person):
        return None
    return "_".join(filter(None, [date, issuer, doc_type, person])) + ".pdf"


def unique_name(name, taken):
    """The name, numbered from _2 up if another document already has it."""
    stem, number = name.removesuffix(".pdf"), 2
    while name in taken:
        name = f"{stem}_{number}.pdf"
        number += 1
    return name


def self_check():
    def name(
        issuer, doc_type, person, date, content="ACME Joe’s Café 2025 2026", category="tax"
    ):
        fields = {
            "issuer": issuer,
            "type": doc_type,
            "person": person,
            "date": date,
            "category": category,
        }
        return build_name(fields, content)

    assert name("Acme", "W2", "Alex", "2025") == "2025_ACME_W2_ALEX.pdf"
    assert name("Joe's Café", "Receipt", "", "2026-04-17") == "2026-04-17_JOES_CAFE_RECEIPT.pdf"
    assert name("Acme", "../W2/", "", "2026-02-30") == "ACME_W2.pdf"
    assert name("Acme", "W2", "", "2019") == "ACME_W2.pdf"
    assert name("Acme", "Bill", "", "2024-08-04", "acme 8/4/24") == "2024-08-04_ACME_BILL.pdf"
    assert name("Acme", "Bill", "", "2999-01-01", "acme 2999") == "ACME_BILL.pdf"
    assert dates_in("8/4/24, 15-Aug-2026, May 2, 2026 13/45/2026") == {
        "2024-08-04",
        "2026-08-15",
        "2026-05-02",
    }
    misread = name("Acme", "Bill", "", "2015-08-15", "acme 08/15/2026")
    assert misread == "2026-08-15_ACME_BILL.pdf"
    unclear = name("Acme", "Bill", "", "2015-08-15", "acme 08/15/2026 08/16/2026")
    assert unclear == "ACME_BILL.pdf"
    assert "2021" not in without_birth_dates("D.0.B. 9/5/2021, Birthday: 09/04/2021")
    assert name("Acme Bank", "Bill", "", "", "AcmeBank") == "ACME_BANK_BILL.pdf"
    assert name("Al Doe", "Note", "Sam", "", "Hi. Sincerely,\nAl Doe") == "NOTE_SAM.pdf"
    assert name("Acme", "Recall", "", "2025", category="other") == "ACME_RECALL.pdf"
    assert "2022" not in without_birth_dates("4y (08/20/2022) x (08/20/2022)")
    assert without_birth_dates("Date of Birth: 9/1/1990 Visit: 5/2/2026").endswith(
        "Visit: 5/2/2026"
    )
    assert without_birth_dates("Total due 5/2/2026") == "Total due 5/2/2026"
    assert name("USDA", "Form", "Alex", "2025", "~ 2025 x*") == "2025_FORM_ALEX.pdf"
    assert name("USDA", "Form", "", "2025", "~ 2025 x*") is None
    assert clean_part("report " * 9) == "REPORT_REPORT_REPORT_REPORT_REPORT"
    assert people_in(["alex", "work", "IVF"], "ALEX went to work") == ["alex"]
    household = (["alex", "sam"], ["rex", "kim"])
    assert fixed_person(*household, "other", "Owner: Alex, Sam. Patient: REX") == "rex"
    assert fixed_person(*household, "tax", "Alex, Sam and Kim") == "JOINT"
    assert fixed_person(*household, "insurance", "Alex and Kim") == "kim"
    assert fixed_person(*household, "other", "Alex and SAM") == "JOINT"
    assert fixed_person(*household, "tax", "Alex") == "alex"
    assert fixed_person([], [], "other", "Alex and Sam") is None
    assert name("Acme", "", "Alex", "2025") is None
    assert name("", "Letter", "", "2025") is None
    assert unique_name("A.pdf", {"B.pdf"}) == "A.pdf"
    assert unique_name("A.pdf", {"A.pdf", "A_2.pdf"}) == "A_3.pdf"
    assert is_readable("Thank you for your purchase. Total: $12.50 on 8/4/26")
    assert not is_readable("|8 EE Qo « / A & £9 S593 06 00 © / : c= wld Yo ed O")
    assert not is_readable(" \n")
    assert SCAN_NAME_RE.match("Estimate_05052023_170934_000009.pdf")
    assert SCAN_NAME_RE.match("2026-08-17_scan_QuickScanApp.com.pdf")
    assert not SCAN_NAME_RE.match("2025-01-31_ACME_INVOICE_ALEX.pdf")


def name_list(value):
    return [n.strip() for n in value.split(",") if n.strip()]


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--papra-url", required=True)
    p.add_argument("--papra-token-file", required=True)
    p.add_argument("--organization", required=True, help="Papra organization id")
    p.add_argument("--ollama-url", required=True)
    p.add_argument("--ollama-model", required=True)
    p.add_argument("--adults", type=name_list, default=[], help="comma separated")
    p.add_argument("--dependents", type=name_list, default=[], help="comma separated")
    p.add_argument("--dry-run", action="store_true")
    args = p.parse_args()

    self_check()

    now = datetime.datetime.now(datetime.timezone.utc)
    token = read_secret(args.papra_token_file)
    org_url = f"{args.papra_url.rstrip('/')}/api/organizations/{args.organization}"
    docs_url = f"{org_url}/documents"
    tag_ids = {
        t["name"]: t["id"] for t in http_json(f"{org_url}/tags", token=token)["tags"]
    }
    documents = list_documents(docs_url, token)
    taken = {d["name"] for d in documents}
    # By original name, so scans renamed by hand are checked for noise too
    scans = [
        d
        for d in documents
        if SCAN_NAME_RE.match(d["originalName"])
        if OCR_TAG["name"] not in {t["name"] for t in d["tags"]}
    ]

    renamed, needs_ocr, left_inbox, skipped, errors = [], [], [], [], []

    def report(bucket, line):
        bucket.append(line)
        print(line, file=sys.stderr, flush=True)

    for scan in scans:
        old, url = scan["name"], f"{docs_url}/{scan['id']}"
        try:
            content = http_json(url, token=token)["document"]["content"]
            if not is_readable(content):
                age = now - datetime.datetime.fromisoformat(scan["createdAt"])
                if not content.strip() and age < EXTRACTION_GRACE:
                    report(skipped, f"{old}: no text yet")
                    continue
                if not args.dry_run:
                    if OCR_TAG["name"] not in tag_ids:
                        tag = http_json(f"{org_url}/tags", OCR_TAG, token)["tag"]
                        tag_ids[tag["name"]] = tag["id"]
                    http_json(f"{url}/tags", {"tagId": tag_ids[OCR_TAG["name"]]}, token)
                report(needs_ocr, f"{old}: tagged {OCR_TAG['name']}")
                continue
            if not SCAN_NAME_RE.match(old):
                continue
            content = without_birth_dates(content)
            # shortcut: a readable scan the model can't identify is asked about
            # again every run, remember those if they start to pile up
            fields = ask_ollama(
                args.ollama_url.rstrip("/"),
                args.ollama_model,
                content,
                people_in(tag_ids, content),
            )
            fixed = fixed_person(
                args.adults, args.dependents, fields["category"], content
            )
            if fixed:
                fields["person"] = fixed
            new = build_name(fields, content)
            if new is None:
                report(skipped, f"{old}: model could not identify it")
                continue
            new = unique_name(new, taken)
            if not args.dry_run:
                http_json(url, {"name": new}, token, method="PATCH")
            taken.add(new)
            scan["name"] = new
            report(renamed, f"{old} -> {new}")
        except (OSError, ValueError, KeyError) as err:
            report(errors, f"{old}: {err!r}")

    for doc in documents:
        name = doc["name"]
        if SCAN_NAME_RE.match(name) or not SCAN_NAME_RE.match(doc["originalName"]):
            continue
        if INBOX_TAG not in {t["name"] for t in doc["tags"]}:
            continue
        try:
            if not args.dry_run:
                url = f"{docs_url}/{doc['id']}/tags/{tag_ids[INBOX_TAG]}"
                http_json(url, token=token, method="DELETE")
            report(left_inbox, f"{name}: removed {INBOX_TAG} tag")
        except (OSError, ValueError, KeyError) as err:
            report(errors, f"{name}: {err!r}")

    print(
        json.dumps(
            {
                "dry_run": args.dry_run,
                "renamed": renamed,
                "needs_ocr": needs_ocr,
                "left_inbox": left_inbox,
                "skipped": skipped,
                "errors": errors,
            }
        )
    )
    sys.exit(1 if errors else 0)


if __name__ == "__main__":
    main()
