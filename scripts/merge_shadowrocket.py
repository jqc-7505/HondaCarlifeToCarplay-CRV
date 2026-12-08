#!/usr/bin/env python3
"""Merge a local-CarPlay routing fragment into a NEW profile; preserve company rules/nodes/DNS.
Never uploads data or overwrites the input. No default routes or entire private networks are added.
"""
from __future__ import annotations
import argparse, hashlib, ipaddress, json, pathlib, re

MARKER = '# 型格 CarLife 精确本机分流'

def section_bounds(lines: list[str], name: str) -> tuple[int, int] | None:
    starts = [i for i, s in enumerate(lines) if s.strip().lower() == '[' + name.lower() + ']']
    if len(starts) > 1: raise ValueError('duplicate section: ' + name)
    if not starts: return None
    start = starts[0]
    end = next((i for i in range(start + 1, len(lines)) if re.fullmatch(r'\[[^\]]+\]', lines[i].strip())), len(lines))
    return start, end

def merge(original: str, fragment: str) -> str:
    frag = fragment.splitlines(); general = section_bounds(frag, 'General'); rules = section_bounds(frag, 'Rule')
    if not general or not rules: raise ValueError('fragment requires General and Rule')
    additions = []
    for line in frag[general[0] + 1:general[1]]:
        text = line.strip()
        if not text or text.startswith('#'): continue
        key, sep, value = text.partition('=')
        if not sep or key.strip() != 'tun-excluded-routes': raise ValueError('unsupported General key in fragment')
        for route in value.split(','):
            route = route.strip(); network = ipaddress.ip_network(route, strict=True)
            if network.prefixlen != network.max_prefixlen: raise ValueError('only exact host routes are accepted')
            local_v4 = network.version == 4 and any(network.network_address in ipaddress.ip_network(cidr) for cidr in ['10.0.0.0/8','172.16.0.0/12','192.168.0.0/16'])
            if not local_v4 and route not in ('127.0.0.1/32','224.0.0.251/32','::1/128','ff02::fb/128'):
                raise ValueError('fragment may only bypass private local hosts and loopback/mDNS')
            if route not in additions: additions.append(route)
    new_rules = []
    for line in frag[rules[0] + 1:rules[1]]:
        text = line.strip()
        if not text or text.startswith('#'): continue
        parts = text.split(',')
        if len(parts) != 4 or parts[0] not in ('IP-CIDR','IP-CIDR6') or parts[2:] != ['DIRECT','no-resolve']:
            raise ValueError('only exact direct IP rules are accepted')
        network = ipaddress.ip_network(parts[1], strict=True)
        if network.prefixlen != network.max_prefixlen or parts[1] not in additions: raise ValueError('rule must match an excluded host')
        if text not in new_rules: new_rules.append(text)
    if not additions or not new_rules: raise ValueError('empty routing fragment')
    lines = original.splitlines()
    bounds = section_bounds(lines, 'General')
    if bounds is None:
        lines = ['[General]', 'tun-excluded-routes = '+', '.join(additions), ''] + lines
    else:
        start, end = bounds
        indices = [i for i in range(start + 1,end) if re.match(r'^\s*tun-excluded-routes\s*=', lines[i], re.I)]
        existing = []
        for i in indices:
            value = lines[i].split('=',1)[1].split('#',1)[0]
            for item in value.split(','):
                item = item.strip()
                if item and item not in existing: existing.append(item)
        merged = existing + [x for x in additions if x not in existing]
        setting = 'tun-excluded-routes = '+', '.join(merged)
        if indices:
            lines[indices[0]] = setting
            for i in reversed(indices[1:]): del lines[i]
        else: lines.insert(start + 1,setting)
    bounds = section_bounds(lines,'Rule')
    if bounds is None:
        lines += ['', '[Rule]', MARKER] + new_rules
    else:
        start,end = bounds
        # Move only the exact generated rules above any broad company/FINAL matches.
        content = [s for s in lines[start + 1:end] if s.strip() not in new_rules and s.strip() != MARKER]
        lines[start + 1:end] = [MARKER] + new_rules + content
    return '\n'.join(lines).rstrip()+'\n'

def main() -> None:
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--input',required=True,type=pathlib.Path);parser.add_argument('--fragment',required=True,type=pathlib.Path)
    parser.add_argument('--output',required=True,type=pathlib.Path);args=parser.parse_args()
    if args.output.resolve() in (args.input.resolve(),args.fragment.resolve()): raise SystemExit('OUTPUT_MUST_BE_A_NEW_COPY')
    original=args.input.read_bytes();fragment=args.fragment.read_text(encoding='utf-8-sig')
    result=merge(original.decode('utf-8-sig'),fragment).encode('utf-8')
    with args.output.open('xb') as f:f.write(result)
    assert args.input.read_bytes()==original
    report={'input_sha256':hashlib.sha256(original).hexdigest(),'output_sha256':hashlib.sha256(result).hexdigest(),
            'input_unchanged':True,'added_default_route':False,'nodes_dns_company_rules_preserved':True}
    report_path=args.output.with_suffix(args.output.suffix+'.merge-report.json')
    with report_path.open('x',encoding='utf-8') as f:json.dump(report,f,indent=2);f.write('\n')
    print('MERGE_OK; INPUT_UNCHANGED; OUTPUT='+str(args.output.resolve()))
if __name__=='__main__':main()
