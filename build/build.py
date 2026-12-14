#!/usr/bin/env python3
"""Genera index.html y epg.json de TV Libre.

Uso: python3 build/build.py RUTA_TDTCHANNELS RUTA_IPTV_ES_M3U [RUTA_EPG_XML_GZ]
"""
import gzip, json, re, sys, time
from datetime import datetime
from pathlib import Path
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parent.parent


def parse_md(path, kind):
    out, sec = [], 'Otros'
    for line in open(path, encoding='utf8'):
        if line.startswith('## ') or line.startswith('### '):
            sec = line.lstrip('#').strip()
            continue
        if not line.startswith('| ') or line.startswith(('| Canal', '| Emisora', '| -')):
            continue
        c = [x.strip() for x in line.strip().strip('|').split(' | ')]
        if len(c) < 4:
            continue
        links = re.findall(r'\[([^\]]+)\]\(([^)\s]+)\)', c[1])
        web = (re.findall(r'\((http[^)]+)\)', c[2]) + [''])[0]
        logo = (re.findall(r'\((http[^)]+)\)', c[3]) + [''])[0]
        epg = c[4] if len(c) > 4 and c[4] not in ('-', '') else ''
        item = {'n': c[0], 'g': sec, 's': [[t, u] for t, u in links if '[' not in u],
                'w': web, 'l': logo, 'k': kind}
        if epg:
            item['e'] = epg
        out.append(item)
    return out


def parse_m3u(path):
    out, meta = [], None
    for line in open(path, encoding='utf8'):
        line = line.strip()
        if line.startswith('#EXTINF'):
            g = re.search(r'group-title="([^"]*)"', line)
            lo = re.search(r'tvg-logo="([^"]*)"', line)
            meta = {'n': line[line.rfind(',') + 1:].strip(),
                    'g': ((g.group(1) if g and g.group(1) else 'iptv-org').split(';')[0]),
                    'l': lo.group(1) if lo else '', 'w': '', 'k': 'tv'}
        elif line and not line.startswith('#') and meta:
            meta['s'] = [['m3u8', line]]
            out.append(meta)
            meta = None
    return out


def xmltv_time(s):
    s = s.strip()
    fmt = '%Y%m%d%H%M%S %z' if ' ' in s else '%Y%m%d%H%M%S'
    return int(datetime.strptime(s, fmt).timestamp())


def parse_epg(path, ids, hours=30):
    now = int(time.time())
    limit = now + hours * 3600
    opener = gzip.open if str(path).endswith('.gz') else open
    epg = {}
    with opener(path, 'rb') as f:
        for _, el in ET.iterparse(f, events=('end',)):
            if el.tag != 'programme':
                if el.tag == 'channel':
                    el.clear()
                continue
            ch = el.get('channel', '')
            if ch in ids:
                try:
                    a, b = xmltv_time(el.get('start')), xmltv_time(el.get('stop'))
                except (TypeError, ValueError):
                    a = b = 0
                if b > now and a < limit:
                    t = (el.findtext('title') or '').strip()
                    d = (el.findtext('desc') or '').strip()[:160]
                    epg.setdefault(ch, []).append([a, b, t, d] if d else [a, b, t])
            el.clear()
    for v in epg.values():
        v.sort()
    return epg


def tdt_date(tdt):
    import subprocess
    try:
        return int(subprocess.check_output(['git', '-C', str(tdt), 'log', '-1', '--format=%ct'], text=True).strip())
    except Exception:
        return int(time.time())


def main():
    tdt, io_es = Path(sys.argv[1]), Path(sys.argv[2])
    data = {
        'tdt': parse_md(tdt / 'TELEVISION.md', 'tv'),
        'tdtr': parse_md(tdt / 'RADIO.md', 'radio'),
        'ioes': parse_m3u(io_es),
        'updated': tdt_date(tdt),
    }
    nk = lambda s: re.sub(r'[^a-z0-9]', '', re.sub(r'\(.*?\)|\[.*?\]', '', s.lower()))
    io = {nk(c['n']): c for c in data['ioes']}
    for c in data['tdt']:  # señal alternativa de iptv-org para canales que en TDTChannels solo tienen web
        if not c['s'] and nk(c['n']) in io:
            c['s'] = io[nk(c['n'])]['s']
    for k in ('tdt', 'tdtr', 'ioes'):
        if len(data[k]) < 50:
            sys.exit(f'Lista {k} sospechosamente corta ({len(data[k])}); no se publica.')
    tpl = (ROOT / 'build' / 'template.html').read_text(encoding='utf8')
    blob = json.dumps(data, ensure_ascii=False, separators=(',', ':')).replace('</', '<\\/')
    (ROOT / 'index.html').write_text(tpl.replace('__DATA__', blob), encoding='utf8')
    (ROOT / 'data.json').write_text(json.dumps(data, ensure_ascii=False, separators=(',', ':')), encoding='utf8')
    print('canales', {k: len(data[k]) for k in ('tdt', 'tdtr', 'ioes')})

    if len(sys.argv) > 3 and Path(sys.argv[3]).exists():
        ids = {c['e'] for c in data['tdt'] if c.get('e')}
        try:
            epg = parse_epg(sys.argv[3], ids)
        except Exception as e:  # la guía es opcional: si falla, se mantiene la anterior
            print('EPG no disponible:', e)
            return
        if epg:
            (ROOT / 'epg.json').write_text(json.dumps(epg, ensure_ascii=False, separators=(',', ':')), encoding='utf8')
            print('epg canales', len(epg))


if __name__ == '__main__':
    main()
