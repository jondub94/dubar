#!/usr/bin/env python3
"""Regression check for DUBAR reports: looks for the mistakes DUBAR has made before (docs/known-bugs.md).

Run it on the reports from real computers, and CI runs it on the reports of its own runs:

    python3 tests/check-reports.py reports/             # every results.json below the folder
    python3 tests/check-reports.py path/to/results.json

Exit code 0 = no known mistake found, 1 = at least one report repeats a known mistake.
Only the Python standard library is needed; with the jsonschema package the schema is checked as well.
Each rule has the id of its entry in docs/known-bugs.md.
"""
import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
STATUSES = {"OK", "Info", "Warning", "Error", "Skipped"}
STEP_STATUSES = {"ok", "fail", "warn", "n/a", "not_checked", "not_tested"}
SYSTEM_ENROLLMENTS = {"Deploy Authority", "Cloud Authority", "Local Authority"}


def valid_ipv4(h):
    p = h.split(".")
    return len(p) == 4 and all(x.isdigit() and len(x) <= 3 and int(x) <= 255 and not (len(x) > 1 and x[0] == "0") for x in p)


def check(d):
    """Returns a list of (rule id, message) for one results.json."""
    out = []
    findings = d.get("findings") or []
    detected = d.get("detected") or {}
    symptoms = d.get("symptoms")
    symptoms = symptoms.split() if isinstance(symptoms, str) else list(symptoms or [])

    # KB-01: a status that is not one of the five (bash 3.2 on macOS turned "$(case ...)" into the status text)
    try:
        import jsonschema  # noqa: F401  (optional)
        with open(os.path.join(ROOT, "docs", "results.schema.json"), encoding="utf-8") as f:
            schema = json.load(f)
        for e in jsonschema.Draft202012Validator(schema).iter_errors(d):
            out.append(("KB-01", "schema: %s at %s" % (e.message[:120], "/".join(str(x) for x in e.absolute_path))))
    except ImportError:
        pass
    for f in findings:
        if f.get("status") not in STATUSES:
            out.append(("KB-01", "finding '%s' has the status %r" % (f.get("title"), f.get("status"))))
    for lad in d.get("ladders") or []:
        for s in lad.get("steps") or []:
            if s.get("status") not in STEP_STATUSES:
                out.append(("KB-01", "step %s has the status %r" % (s.get("id"), s.get("status"))))

    # KB-02: shell code in the report text (a quoting or parsing mistake in the script)
    for f in findings:
        for key in ("status", "title", "text", "fix"):
            v = f.get(key) or ""
            if re.search(r"\besac\b|;;|\$\(|\$\{|`", v):
                out.append(("KB-02", "shell code in %s of '%s': %r" % (key, f.get("title"), v[:80])))

    # KB-03: boot time read wrong (macOS: usec instead of sec gave 1970 and "20773 days")
    facts = d.get("facts") or {}
    for k in ("Last boot", "Senaste start"):
        m = re.match(r"(\d{4})-", str(facts.get(k, "")))
        if m and int(m.group(1)) < 2000:
            out.append(("KB-03", "%s is %s" % (k, facts[k])))
    for f in findings:
        m = re.search(r"(?:running for|igång i) (\d[\d,\s]*) (?:days|dagar)", f.get("text") or "")
        if m and int(re.sub(r"\D", "", m.group(1))) > 3650:
            out.append(("KB-03", "uptime of %s days in '%s'" % (m.group(1), f.get("title"))))

    # KB-04: battery capacity not read ("?" or a space inside the number, "87  %")
    for f in findings:
        if f.get("area") in ("Battery", "Batteri") and re.search(r"(?:Capacity|Kapacitet) (?:\?|\d+\s{2,})", f.get("text") or ""):
            out.append(("KB-04", "battery capacity not read: %r" % (f.get("text") or "")[:80]))

    # KB-05: Windows' own enrollments counted as management
    if detected.get("management_server") in SYSTEM_ENROLLMENTS:
        out.append(("KB-05", "management_server is %r (a Windows system enrollment, not MDM)" % detected.get("management_server")))

    # KB-06: Fn keys blamed on a desktop computer
    if detected.get("device") == "desktop":
        for f in findings:
            if f.get("status") in ("Error", "Warning") and not f.get("not_applicable") and re.search(r"Fn[- ]?(keys?|tangent)", f.get("text") or "", re.I):
                out.append(("KB-06", "desktop computer, but '%s' (%s) is about Fn keys" % (f.get("title"), f.get("status"))))

    # KB-07: the network ladder judged a dead adapter while another one had an address and a default route
    for lad in d.get("ladders") or []:
        if lad.get("id") != "network" or lad.get("failed_at") not in ("net.1", "net.2"):
            continue
        n1 = next((s for s in lad.get("steps") or [] if s.get("id") == "net.1"), {})
        raw = n1.get("raw") or ""
        others = re.split(r"Other adapters: |Andra kort: ", raw)
        if len(others) > 1:
            for a in others[1].split("; "):
                ip = re.search(r"IPv4 (\d+\.\d+\.\d+\.\d+)", a)
                if ip and not ip.group(1).startswith("169.254.") and "metric" in a:
                    out.append(("KB-07", "network fails at %s, but another adapter has %s and a default route" % (lad.get("failed_at"), ip.group(1))))

    # KB-08: a printer address that is not a valid IP reported as "not responding" (or tested as octal)
    for f in findings:
        t = f.get("title") or ""
        if t.startswith(("Printer not responding", "Skrivaren svarar inte")):
            m = re.search(r"(?:printer at|Skrivaren på) (\S+) ", f.get("text") or "")
            if m and re.fullmatch(r"[\d.]+", m.group(1)) and not valid_ipv4(m.group(1)):
                out.append(("KB-08", "'%s' tested the address %s, which is not a valid IP address" % (t, m.group(1))))

    # KB-09: "no printers installed" as an error when printing was not the problem
    if "printer" not in symptoms:
        for f in findings:
            if f.get("title") in ("Installed printers", "Installerade skrivare") and f.get("status") == "Error":
                out.append(("KB-09", "no printers is an Error although the symptom was %s" % " ".join(symptoms)))

    # KB-10: an anonymized report that still holds an address, e-mail or MAC (an IP at the end of a sentence slipped through)
    if d.get("anonymized") is True:
        text = json.dumps(d, ensure_ascii=False)
        for m in re.finditer(r"(?<![\w.-])(?:10|192\.168|172\.(?:1[6-9]|2\d|3[01]))(?:\.\d{1,3}){2,3}(?!\.?\d)", text):
            if valid_ipv4(m.group(0)):
                out.append(("KB-10", "anonymized report still holds the address %s" % m.group(0))); break
        m = re.search(r"[A-Za-z0-9._%+-]+@(?!example\.invalid)[A-Za-z0-9.-]+\.[A-Za-z]{2,}", text)
        if m:
            out.append(("KB-10", "anonymized report still holds the e-mail address %s" % m.group(0)))
        m = re.search(r"(?<![0-9A-Fa-f:-])(?:[0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}(?![0-9A-Fa-f:-])", text)
        if m and not re.fullmatch(r"(?:00[:-]){5}00|(?:ff[:-]){5}ff", m.group(0), re.I):
            out.append(("KB-10", "anonymized report still holds the MAC address %s" % m.group(0)))

    # KB-11: a Windows version newer than the tool's list called "out of support" (26H2, build 26300, was missing from it)
    win = str((d.get("facts") or {}).get("Windows") or "")
    bm = re.search(r"build (\d+)", win)
    for f in findings:
        if f.get("title") in ("Windows support", "Windows-support") and f.get("status") == "Warning" and bm and int(bm.group(1)) > 26100 \
                and re.search(r"ended long ago|upphörde för länge sedan", f.get("text") or ""):
            out.append(("KB-11", "build %s is called out of support although the tool does not know it" % bm.group(1)))

    # KB-12: macOS judged Apple's internal T2/iBridge link (en4, never has IPv4) while a real adapter was active with an address
    # (the old results.json has no MAC address, so the signature is: net.3 "no IPv4 address", another active en* with an IPv4 address)
    if "macOS" in facts:
        for lad in d.get("ladders") or []:
            if lad.get("id") != "network" or lad.get("failed_at") != "net.3":
                continue
            steps = lad.get("steps") or []
            n1 = next((s for s in steps if s.get("id") == "net.1"), {})
            n3 = next((s for s in steps if s.get("id") == "net.3"), {})
            if not re.search(r"no IPv4 address|ingen IPv4-adress", n3.get("text") or ""):
                continue
            raw = n1.get("raw") or ""
            judged = re.match(r"(?:Judged|Bedömt): (\S+)", raw)
            others = re.split(r"Other adapters: |Andra kort: ", raw)
            for a in re.split(r"[;\n]", others[1]) if len(others) > 1 else []:
                ip = re.search(r"^\s*(\S+) \(active\), IPv4 (\d+\.\d+\.\d+\.\d+)", a)
                if ip:
                    out.append(("KB-12", "network judged %s, which has no IPv4 address (the T2/iBridge link?), while %s is active with %s" % (judged.group(1) if judged else "?", ip.group(1), ip.group(2)))); break
            if re.search(r"ac:de:48:00:11:22|iBridge", raw) and not re.search(r"Skipped|Hoppades över", raw):
                out.append(("KB-12", "the iBridge link is named in the network ladder"))
    return out


def files(args):
    for a in args:
        if os.path.isdir(a):
            for dp, _, fn in os.walk(a):
                if "results.json" in fn:
                    yield os.path.join(dp, "results.json")
        else:
            yield a


def main(argv):
    try:
        sys.stdout.reconfigure(errors="replace")   # a Windows console may not be able to print å, ä, ö in titles
    except AttributeError:
        pass
    if len(argv) < 2 or argv[1] in ("-h", "--help"):
        print(__doc__.strip())
        return 0 if len(argv) > 1 else 2
    bad = 0; n = 0
    for p in sorted(files(argv[1:])):
        n += 1
        try:
            with open(p, encoding="utf-8-sig") as f:
                d = json.load(f)
        except (OSError, ValueError) as e:
            print("FAIL %s: KB-01 results.json cannot be read: %s" % (p, e)); bad += 1; continue
        problems = check(d)
        if problems:
            bad += 1
            print("FAIL %s (DUBAR %s)" % (p, d.get("version", "?")))
            for rid, msg in problems:
                print("     %s %s" % (rid, msg))
        else:
            print("ok   %s" % p)
    if not n:
        print("No results.json found"); return 1
    print("%d report(s), %d with a known mistake" % (n, bad))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
