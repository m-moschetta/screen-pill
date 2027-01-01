#!/usr/bin/env python3
"""Scrive l'elenco degli aggiornamenti (appcast) che l'app legge: solo l'ultima versione.
Uso: appcast.py VERSIONE URL_DELLO_ZIP 'sparkle:edSignature="…" length="…"' CARTELLA_NOTE > appcast.xml"""
import sys, pathlib
from email.utils import formatdate
version, url, signature, notes = sys.argv[1:5]
def note(lang):
    text = (pathlib.Path(notes) / f"{version}.{lang}.md").read_text().strip().replace("]]>", "]]&gt;")
    return f'      <description sparkle:format="markdown" xml:lang="{lang}"><![CDATA[{text}]]></description>'
print(f'''<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Screen Pill</title>
    <item>
      <title>{version}</title>
      <pubDate>{formatdate()}</pubDate>
      <sparkle:version>{version}</sparkle:version>
      <sparkle:shortVersionString>{version}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>14.4</sparkle:minimumSystemVersion>
{note("en")}
{note("it")}
      <enclosure url="{url}" type="application/octet-stream" {signature}/>
    </item>
  </channel>
</rss>''')
