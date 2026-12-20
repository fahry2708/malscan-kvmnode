#!/usr/bin/env python3
"""Kirim RINGKASAN.txt hasil jalankan-semua.sh lewat SMTP, laporan per node sebagai lampiran.

Variabel lingkungan: EMAIL_KE (dipisah spasi), EMAIL_DARI, SMTP_HOST, SMTP_PORT,
SMTP_USER, SMTP_PASS (opsional), SUBJ.
"""
import glob
import os
import smtplib
import ssl
import sys
from email.message import EmailMessage
from email.utils import formatdate, make_msgid


def main(out):
    m = EmailMessage()
    m["Subject"] = os.environ.get("SUBJ", "malscan-kvmnode")
    m["From"] = os.environ["EMAIL_DARI"]
    m["To"] = ", ".join(os.environ["EMAIL_KE"].split())
    m["Date"] = formatdate(localtime=True)
    m["Message-ID"] = make_msgid(domain=os.environ["EMAIL_DARI"].split("@")[-1])
    with open(os.path.join(out, "RINGKASAN.txt"), encoding="utf-8", errors="replace") as f:
        body = f.read()
    m.set_content(body + f"\n\nDetail lengkap di server: {out}/<node>/laporan.tsv\n")
    for f in sorted(glob.glob(os.path.join(out, "*", "laporan.tsv"))):
        node = os.path.basename(os.path.dirname(f))
        with open(f, "rb") as fh:
            data = fh.read()
        if data:
            m.add_attachment(data, maintype="text", subtype="tab-separated-values",
                             filename=f"{node}-laporan.tsv")
    host = os.environ.get("SMTP_HOST", "localhost")
    port = int(os.environ.get("SMTP_PORT", "25"))
    if port == 465:
        s = smtplib.SMTP_SSL(host, port, timeout=60, context=ssl.create_default_context())
    else:
        s = smtplib.SMTP(host, port, timeout=60)
    s.ehlo()
    if port != 465 and s.has_extn("starttls"):
        s.starttls(context=ssl.create_default_context())
        s.ehlo()
    if os.environ.get("SMTP_USER"):
        s.login(os.environ["SMTP_USER"], os.environ.get("SMTP_PASS", ""))
    s.send_message(m)
    s.quit()


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("pemakaian: kirim-email.py FOLDER-HASIL")
    main(sys.argv[1])
