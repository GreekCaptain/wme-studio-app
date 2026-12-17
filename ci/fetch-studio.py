#!/usr/bin/env python3
"""Puts WME Studio into the app while it is built: downloads the Studio file at STUDIO_FILE_URL (a GitHub secret, so
an unreleased Studio never sits in this public repository) with the libraries and data files its header names, into
App/Web/Studio/, with studio.json describing them. Without the secret the app is built without a Studio of its own
and downloads one when it starts."""
import json
import os
import re
import sys
import urllib.parse
import urllib.request

OUT = os.path.join(os.path.dirname(__file__), '..', 'App', 'Web', 'Studio')


def get(url):
    request = urllib.request.Request(url, headers={'User-Agent': 'WME Studio app build'})
    with urllib.request.urlopen(request, timeout=120) as response:
        return response.read().decode('utf-8')


def main():
    address = os.environ.get('STUDIO_FILE_URL', '').strip()
    if not address:
        print('::notice::No STUDIO_FILE_URL secret: the app is built without a Studio of its own.')
        return
    source = get(address)
    match = re.search(r'==UserScript==(.*?)==/UserScript==', source, re.S)
    if not match:
        sys.exit('::error::The STUDIO_FILE_URL address does not give a WME Studio file.')
    header = []
    for line in match.group(1).splitlines():
        found = re.match(r'\s*//\s*@(\S+)\s+(.*?)\s*$', line)
        if found:
            header.append((found.group(1), found.group(2)))

    os.makedirs(OUT, exist_ok=True)
    requires, resources = [], {}
    for index, (key, value) in enumerate(item for item in header if item[0] == 'require'):
        name = f'require-{index + 1}.txt'
        with open(os.path.join(OUT, name), 'w', encoding='utf-8') as file:
            file.write(get(urllib.parse.urljoin(address, value)))
        requires.append(name)
    for key, value in header:
        if key != 'resource':
            continue
        label, _, link = value.partition(' ')
        name = f'resource-{label}.txt'
        with open(os.path.join(OUT, name), 'w', encoding='utf-8') as file:
            file.write(get(urllib.parse.urljoin(address, link.strip())))
        resources[label] = name
    with open(os.path.join(OUT, 'main.txt'), 'w', encoding='utf-8') as file:
        file.write(source)
    value = lambda key, default='': next((v for k, v in header if k == key), default)
    manifest = {
        'name': value('name', 'WME Studio'),
        'version': value('version'),
        'matches': [v for k, v in header if k in ('match', 'include')],
        'main': 'main.txt',
        'requires': requires,
        'resources': resources,
    }
    with open(os.path.join(OUT, 'studio.json'), 'w', encoding='utf-8') as file:
        json.dump(manifest, file, indent=1)
    print(f'WME Studio {manifest["version"]} is in the app ({len(requires)} libraries, {len(resources)} data files).')


main()
